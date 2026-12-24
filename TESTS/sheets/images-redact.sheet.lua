-- Feature images.redact (TESTS/sheets/features.lua): `:Image redact` opens the image under the cursor in a zen
-- window in censor mode; `v`, a move and `<CR>` mark a box, `w` burns it in with ImageMagick and writes
-- `hello.redacted.png` beside the source, which stays untouched. The pixel size comes from the PNG header (no
-- `magick identify` on the way in); magick runs for real where installed and draws the copy; on a runner without it
-- a stand-in takes the draw, and the sheet proves the draw was asked for the copy. The child has no terminal that draws
-- pictures: the bytes for the terminal are counted, not sent.
return {
  id = "images.redact",
  feature = "images.redact",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: :Image redact marks a box and w writes a redacted copy beside the image",
  engine = "rpc",
  requires = { { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" } },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.tools({ magick = {} })
        _G.desk({ display = { assume_supported = true } })
        _G.count_pictures()]],
      note = "a note that links two images, images.nvim set up (the terminal taken as image-capable)",
    },
    { lua = [[_G.cursor_on("hello.png")]], note = "the cursor on the link to hello.png" },
    { keys = ":Image redact<CR>", note = ":Image redact" },
    {
      wait = [[require("images.redact").is_open() and _G.sent > 0 or _G.loud() ~= ""]],
      timeout = 10000,
      note = "the censor window is open and its picture was sent",
    },
    { expect = [[_G.eq(_G.loud(), "")]], note = "nothing was said at warning level" },
    {
      expect = [[_G.real.magick or _G.eq(#_G.stand_in_calls("magick"), 0)]],
      note = "opening it started no magick: the size came from the header",
    },
    { keys = "v", note = "v: a keyboard selection" },
    { keys = "lllljj", note = "four cells right, two down" },
    {
      lua = [[local select, rect = require("images.zen").selection()
        local cell = { w = select.rect.w / select.box.cols, h = select.rect.h / select.box.rows }
        _G.marked, _G.cell = rect, cell]],
      note = "what is marked, in pixels, and how large a cell is on the picture",
    },
    { keys = "<CR>", note = "<CR>: the box is taken" },
    {
      -- a person sees the preview before `w`; and two stand-ins at once lose log lines on Windows
      -- (testing.nvim task fake-programs-gleichzeitige-aufrufe-unter-windows-verlieren)
      wait = [[_G.real.magick and _G.sent >= 2 or _G.loud():find("older set of boxes", 1, true) ~= nil]],
      timeout = 15000,
      note = "the preview with the box burned in has answered",
    },
    { keys = "w", note = "w" },
    {
      -- with a stand-in: the call of `w`, not the one of the preview drawn when the box was taken
      wait = [[_G.real.magick and (_G.noted("redacted copy saved") or _G.loud() ~= "")
        or _G.stand_in_named("magick", _G.desk_root .. "/assets/hello.redacted.")]],
      timeout = 15000,
      note = "the copy is written",
    },
    {
      expect = [[(function()
        local copy = _G.desk_root .. "/assets/hello.redacted.png"
        if _G.real.magick then return _G.eq(_G.loud(), "") and _G.exists(copy) end
        if _G.stand_in_named("magick", _G.desk_root .. "/assets/hello.redacted.") then return true end
        error("no magick call names hello.redacted.*: " .. vim.inspect(_G.stand_in_calls("magick")), 0)
      end)()]],
      note = "hello.redacted.png beside the source",
    },
    {
      expect = [[(function()
        if not _G.real.magick then return true end
        local source, copy = _G.rgb(_G.desk_root .. "/assets/hello.png"), _G.rgb(_G.desk_root .. "/assets/hello.redacted.png")
        _G.eq(#copy, 160 * 48 * 3)
        -- the marked part with one cell around it, cut off at the edge of the picture
        local left = math.max(0, _G.marked.x - math.ceil(_G.cell.w))
        local top = math.max(0, _G.marked.y - math.ceil(_G.cell.h))
        local right = math.min(159, _G.marked.x + _G.marked.w - 1 + math.ceil(_G.cell.w))
        local bottom = math.min(47, _G.marked.y + _G.marked.h - 1 + math.ceil(_G.cell.h))
        local covered = 0
        for y = 0, 47 do
          for x = 0, 159 do
            local at = (y * 160 + x) * 3
            local was, is = source:sub(at + 1, at + 3), copy:sub(at + 1, at + 3)
            local inside = x >= left and x <= right and y >= top and y <= bottom
            if inside and was ~= "\0\0\0" then covered = covered + 1 end
            if is ~= (inside and "\0\0\0" or was) then
              error(("pixel %d,%d (%s the box %d,%d %d,%d) is %s, was %s"):format(x, y, inside and "in" or "outside",
                left, top, right, bottom, vim.inspect(is), vim.inspect(was)), 0)
            end
          end
        end
        return covered > 0
      end)()]],
      timeout = 30000,
      note = "in the copy the marked part and one cell around it are black, every other pixel is as before",
    },
    {
      expect = [[_G.eq(vim.fn.getfsize(_G.desk_root .. "/assets/hello.png"), 650)]],
      note = "the source is untouched",
    },
  },
  manual = {
    "Once in WezTerm: the box marked with the mouse sits on the screen where it was drawn",
  },
}
