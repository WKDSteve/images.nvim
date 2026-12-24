-- Feature images.zen-zoom (TESTS/sheets/features.lua): `+` in the zen window shows part of the picture larger: the
-- part is a file that ImageMagick cuts out (images.convert.crop, asynchronous), and the zen window sends it in place
-- of the whole picture. magick runs for real where installed; on a runner without it the stand-in takes the cut and
-- the sheet proves the cut was asked for. The child has no terminal that draws pictures: the bytes are counted.
return {
  id = "images.zen-zoom",
  feature = "images.zen-zoom",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: + and - in the zen window zoom around the middle, the part cut out with magick",
  engine = "rpc",
  requires = { { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" } },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.tools({ magick = {} })
        _G.desk({ display = { assume_supported = true } })
        _G.count_pictures()
        -- larger than the fixture (160x48), which is at the closest zoom after one step
        _G.px = { width = 160, height = 48 }
        if _G.real.magick then
          local hello = _G.desk_root .. "/assets/hello.png"
          _G.magick({ hello, "-resize", "400%", hello })
          _G.px = { width = 640, height = 192 }
        end
        -- whether the middle of a crop geometry is the middle of the picture, to a pixel
        function _G.around_the_middle(geometry)
          local w, h, x, y = geometry:match("^(%d+)x(%d+)%+(%d+)%+(%d+)")
          if math.abs(x + w / 2 - _G.px.width / 2) <= 1 and math.abs(y + h / 2 - _G.px.height / 2) <= 1 then return true end
          error(geometry .. " is not the middle of the picture", 0)
        end]],
      note = "a note that links two images, images.nvim set up (the terminal taken as image-capable)",
    },
    { lua = [[_G.cursor_on("hello.png")]], note = "the cursor on the link to hello.png" },
    { keys = ":Image zen<CR>", note = ":Image zen" },
    {
      wait = [[require("images.zen").is_open() and _G.sent > 0]],
      timeout = 10000,
      note = "the zen window is open and its picture was sent",
    },
    { lua = [[_G.sent = 0]], note = "from here on the pictures sent are counted anew" },
    { keys = "+", note = "+" },
    {
      wait = [[_G.real.magick and (_G.sent > 0 or _G.loud() ~= "") or #_G.stand_in_calls("magick") >= 1]],
      timeout = 15000,
      note = "the part is cut out and shown",
    },
    {
      expect = [[(function()
        if _G.real.magick then return _G.eq(_G.loud(), "") and _G.eq(_G.sent, 1) end
        local argv = _G.stand_in_calls("magick")[1].argv
        return vim.tbl_contains(argv, "-crop")
      end)()]],
      note = "the larger part went to the terminal once (with a stand-in: a crop was asked for)",
    },
    {
      expect = [[(function()
        if not _G.real.magick then
          local argv = _G.stand_in_calls("magick")[1].argv
          for i, arg in ipairs(argv) do
            if arg == "-crop" then return _G.around_the_middle(argv[i + 1]) end
          end
          return false
        end
        local rect = require("images.zen").viewport()
        local size = ("%dx%d+%d+%d"):format(rect.w, rect.h, rect.x, rect.y)
        -- the same part, cut out here: what went to the terminal is that part of the picture, not another
        local part = vim.fn.tempname() .. ".png"
        _G.magick({ _G.desk_root .. "/assets/hello.png", "-crop", size, "+repage", part })
        return rect.w < 640 and _G.around_the_middle(size) and _G.rgb(_G.draws[#_G.draws].file) == _G.rgb(part)
      end)()]],
      timeout = 30000,
      note = "the part is the middle of the picture, and that part is what was sent",
    },
    { keys = "+", note = "+ again" },
    {
      wait = [[not _G.real.magick or _G.sent == 2]],
      timeout = 15000,
      note = "a smaller part, larger on the screen",
    },
    { lua = [[_G.closest = _G.real.magick and require("images.zen").viewport().w]], note = "how wide it is" },
    { keys = "-", note = "-" },
    {
      wait = [[(function()
        if not _G.real.magick then return true end
        local rect = require("images.zen").viewport()
        return _G.sent == 3 and rect.w > _G.closest and rect.w < 640
          and _G.around_the_middle(("%dx%d+%d+%d"):format(rect.w, rect.h, rect.x, rect.y))
      end)()]],
      timeout = 15000,
      note = "one step out, still around the middle",
    },
    { keys = "-", note = "- again" },
    {
      wait = [[(function()
        if not _G.real.magick then return true end
        local rect = require("images.zen").viewport()
        return _G.sent == 4 and rect.w == 640 and rect.h == 192
          and vim.fs.basename(_G.draws[#_G.draws].file) == "hello.png"
      end)()]],
      timeout = 15000,
      note = "the whole picture again, from its own file",
    },
    { keys = "q", note = "q closes the zen window" },
    { wait = [[not require("images.zen").is_open()]], timeout = 3000, note = "it is gone" },
  },
  manual = {
    "In WezTerm: + and - in the zen window change the picture without a visible delay",
  },
}
