-- Feature images.ascii (TESTS/sheets/features.lua): what `:Image` does in a terminal without pictures while ImageMagick
-- is still at work, as it is for a second or more on a large photo. The sheet holds its answers back until it has
-- looked (`_G.let_go`), so nothing here depends on how fast the machine is: the float is there with "drawing…" before
-- the answer, the editor takes keys, a cursor that moves on takes the float with it, and an SVG, whose size only
-- ImageMagick knows, gets its shape afterwards. On a runner without magick the stand-in answers without pixels: the
-- float then closes and the failure is said.
return {
  id = "images.ascii-waiting",
  feature = "images.ascii",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: :Image in a terminal without pictures shows drawing… at once and lets the editor go on",
  engine = "rpc",
  sizes = { { rows = 40, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.tools({ magick = {} })
        local svg = vim.fn.getcwd() .. "/TESTS/sheets/fixtures/half.svg"
        _G.desk()
        assert(vim.uv.fs_copyfile(svg, _G.desk_root .. "/assets/half.svg"))
        vim.api.nvim_buf_set_lines(0, -1, -1, false, { "", "![half](assets/half.svg)" })
        _G.held = {}
        local system = vim.system
        vim.system = function(argv, opts, on_exit)
          if not on_exit then return system(argv, opts) end
          return system(argv, opts, function(res) _G.held[#_G.held + 1] = function() on_exit(res) end end)
        end
        function _G.let_go()
          local answers = _G.held
          _G.held = {}
          for _, answer in ipairs(answers) do answer() end
        end
        -- width and height of the float, and what is written over its cells
        function _G.float()
          local float = _G.floats()[1]
          if not float then return nil, "" end
          local text = {}
          local buf = vim.api.nvim_win_get_buf(float.win)
          for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
            for _, chunk in ipairs(mark[4].virt_text or {}) do text[#text + 1] = chunk[1] end
          end
          return vim.api.nvim_win_get_width(float.win) .. "x" .. vim.api.nvim_win_get_height(float.win), table.concat(text)
        end
        function _G.drawing() return select(2, _G.float()):find("drawing…", 1, true) ~= nil end]],
      note = "a note that links a png and an svg; what magick answers waits for the sheet",
    },
    { lua = [[_G.cursor_on("hello.png")]], note = "the cursor on the link to hello.png" },
    { keys = ":Image<CR>", note = ":Image" },
    {
      expect = [[_G.eq(#_G.floats(), 1) and _G.drawing() and not require("images.ascii").is_drawn()]],
      note = "the float is there at once and says drawing…",
    },
    { keys = ":let g:typed = 'yes'<CR>", note = "a command typed meanwhile" },
    { expect = [[_G.eq(vim.g.typed, "yes") and _G.drawing()]], note = "it ran, and the float waits on" },
    { wait = [[#_G.held > 0]], timeout = 15000, note = "magick is done, its answer held back" },
    { lua = [[_G.let_go()]], note = "the answer arrives" },
    {
      wait = [[require("images.ascii").is_drawn() or _G.loud() ~= ""]],
      timeout = 5000,
      note = "the picture, or the failure is said",
    },
    {
      expect = [[(function()
        if not _G.real.magick then return _G.eq(#_G.floats(), 0) end
        return _G.eq(_G.loud(), "") and not _G.drawing() and _G.eq((_G.float()), "60x9")
      end)()]],
      note = "in the place of drawing…, in the shape of the picture (160x48)",
    },
    { keys = "gg", note = "the cursor moves on" },
    { wait = [[#_G.floats() == 0]], timeout = 3000, note = "the float is gone" },

    {
      lua = [[_G.notes = {}
        vim.v.errmsg = ""
        -- another picture: the sample of the first is kept, magick would not be asked again
        assert(vim.uv.fs_copyfile(_G.desk_root .. "/assets/hello.png", _G.desk_root .. "/assets/photo.png"))
        _G.cursor_on("photo.png")]],
      note = "the cursor on the link to photo.png",
    },
    { keys = ":Image<CR>", note = ":Image" },
    { expect = [[_G.drawing()]], note = "drawing…" },
    { keys = "j", note = "the cursor moves before the picture is there" },
    { wait = [[#_G.floats() == 0]], timeout = 3000, note = "the float closes" },
    { wait = [[#_G.held > 0]], timeout = 15000, note = "magick is done" },
    { lua = [[_G.let_go()]], note = "its answer comes too late" },
    { settle = 1000, note = "time for whatever it would do" },
    {
      expect = [[_G.eq(_G.loud(), "") and _G.eq(vim.v.errmsg, "") and _G.eq(#_G.floats(), 0)]],
      note = "no message, no error, no float",
    },

    { lua = [[_G.cursor_on("half.svg")]], note = "the cursor on the link to the svg (80x24)" },
    { keys = ":Image<CR>", note = ":Image" },
    {
      expect = [[_G.drawing() and _G.eq((_G.float()), "60x25")]],
      note = "drawing…, in the largest box: nobody has said the size yet",
    },
    { wait = [[#_G.held > 0]], timeout = 15000, note = "magick knows the size" },
    { lua = [[_G.let_go()]], note = "the answer arrives" },
    {
      wait = [[(_G.real.magick and _G.float() == "60x9") or (not _G.real.magick and #_G.stand_in_calls("magick") >= 3)]],
      timeout = 5000,
      note = "the float has the shape of the svg",
    },
    { expect = [[not _G.real.magick or _G.drawing()]], note = "and still says drawing…" },
    { wait = [[#_G.held > 0]], timeout = 15000, note = "magick has the pixels" },
    { lua = [[_G.let_go()]], note = "the answer arrives" },
    {
      wait = [[require("images.ascii").is_drawn() or _G.loud() ~= ""]],
      timeout = 5000,
      note = "the picture, or the failure is said",
    },
    {
      expect = [[not _G.real.magick or _G.eq(_G.loud(), "") and _G.eq((_G.float()), "60x9") and not _G.drawing()]],
      note = "the svg is drawn in that shape",
    },
    { keys = "<C-e>", note = "the text scrolls, the cursor stays on its line" },
    { wait = [[#_G.floats() == 0]], timeout = 3000, note = "the float goes: that it was given its shape did not end this" },
  },
  manual = {
    "In a terminal without image support, a photo of 10 megapixels or more: drawing… is there without a delay you notice",
  },
}
