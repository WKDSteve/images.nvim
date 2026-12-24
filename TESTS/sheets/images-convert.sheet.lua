-- Feature images.convert (TESTS/sheets/features.lua): `:Image scale`, `:Image convert` and `:Image optimise` on the
-- image under the cursor of a Markdown note write a copy beside the source through ImageMagick, and say so.
-- Where `magick` is installed it runs for real (what `testing perf` measures: the async `vim.system` of
-- images.proc); on a runner without it a recording stand-in takes the call (`_G.tools`), and the sheet proves the
-- argv names the source and the copy beside it.
return {
  id = "images.convert",
  feature = "images.convert",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: :Image scale, convert and optimise write a copy beside the image under the cursor",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.tools({ magick = {} })
        _G.desk()
        -- for optimise: the same picture without compression and with a comment, so that there is something to save
        if _G.real.magick then
          local a = _G.desk_root .. "/assets/"
          _G.magick({ a .. "hello.png", "-set", "comment", "taken at home", "-define", "png:compression-level=0", a .. "photo.png" })
        end]],
      note = "a note that links two images, images.nvim set up; magick real where installed",
    },
    { lua = [[_G.cursor_on("hello.png")]], note = "the cursor on the link to hello.png" },
    { keys = ":Image scale 50%<CR>", note = ":Image scale 50%" },
    {
      wait = [[_G.real.magick and (_G.noted("scaled: ") or _G.loud() ~= "") or #_G.stand_in_calls("magick") >= 1]],
      timeout = 15000,
      note = "magick has answered (or the stand-in was called)",
    },
    {
      expect = [[(function()
        local copy = _G.desk_root .. "/assets/hello.scaled.png"
        if _G.real.magick then return _G.eq(_G.loud(), "") and _G.noted("scaled: ") and _G.eq(_G.picture(copy), "PNG 80x24") end
        -- magick writes a temporary name beside the copy, images.convert renames it
        local argv = _G.stand_in_calls("magick")[1].argv
        return _G.starts(argv[#argv], _G.desk_root .. "/assets/hello.scaled.")
      end)()]],
      note = "hello.scaled.png beside the source, half as wide and high, and the note says so",
    },
    { keys = ":Image convert webp<CR>", note = ":Image convert webp" },
    {
      wait = [[_G.real.magick and (_G.noted("converted: ") or _G.loud() ~= "") or #_G.stand_in_calls("magick") >= 2]],
      timeout = 15000,
      note = "the conversion is done",
    },
    {
      expect = [[(function()
        local copy = _G.desk_root .. "/assets/hello.webp"
        if _G.real.magick then return _G.eq(_G.loud(), "") and _G.noted("converted: ") and _G.eq(_G.picture(copy), "WEBP 160x48") end
        local argv = _G.stand_in_calls("magick")[2].argv
        return _G.starts(argv[#argv], _G.desk_root .. "/assets/hello.")
          and _G.eq(vim.fn.fnamemodify(argv[#argv], ":e"), "webp")
      end)()]],
      note = "hello.webp beside the source, a WebP by its bytes, of the same size",
    },
    { lua = [[_G.cursor_on("photo.png")]], note = "the cursor on the link to the uncompressed photo.png" },
    { keys = ":Image optimise<CR>", note = ":Image optimise" },
    {
      wait = [[_G.real.magick and #vim.tbl_filter(function(n) return n.msg:find("optim") ~= nil end, _G.notes) > 0
        or #_G.stand_in_calls("magick") >= 3]],
      timeout = 15000,
      note = "the optimisation has answered",
    },
    {
      expect = [[_G.real.magick or #_G.stand_in_calls("magick") == 3]],
      note = "one more magick run for it",
    },
    {
      expect = [[(function()
        if not _G.real.magick then return true end
        local source, copy = _G.desk_root .. "/assets/photo.png", _G.desk_root .. "/assets/photo.optimised.png"
        local function comment(path) return vim.trim(_G.magick({ path, "-format", "%c", "info:" })) end
        return _G.eq(_G.loud(), "") and _G.eq(_G.picture(copy), "PNG 160x48")
          and vim.fn.getfsize(copy) < vim.fn.getfsize(source)
          and _G.eq(comment(source), "taken at home") and _G.eq(comment(copy), "")
          and _G.rgb(copy) == _G.rgb(source)
      end)()]],
      timeout = 30000,
      note = "photo.optimised.png: smaller, without the comment, the same size and the same pixels",
    },
    {
      expect = [[_G.eq(vim.fn.filereadable(_G.desk_root .. "/assets/hello.png"), 1)]],
      note = "the original is still there",
    },
  },
  manual = {
    "Once with a real photo (jpg, from a phone): the optimised copy looks like the source in an image viewer",
  },
}
