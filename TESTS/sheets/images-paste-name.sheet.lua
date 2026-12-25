-- Feature images.paste (TESTS/sheets/features.lua): a count before the paste key asks for the file name first.
-- The clipboard is a stand-in (_helpers.lua).
return {
  id = "images.paste-name",
  feature = "images.paste",
  title = "images.nvim: a count before the paste key asks for the name of the file, and <Esc> there writes nothing",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  fakes = { "powershell", "pngpaste", "wl-paste", "xclip" },
  prompts = "real",
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  _G.desk()
  _G.clipboard_stand_in()
  _G.clip = _G.desk_root .. "/assets/hello.png"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# Notes", "", "", "" })
  vim.bo.filetype = "markdown" -- the child detects no file types; the keys come with this one
  function _G.files() return vim.fn.readdir(_G.desk_root .. "/assets") end]],
      note = "a note, the clipboard (a stand-in) holds a picture",
    },
    { lua = [[vim.api.nvim_win_set_cursor(0, { 3, 0 })]], note = "an empty line" },
    { input = "1\\iv", note = "a count before the paste key (<leader>iv)" },
    {
      wait = [[vim.fn.mode() == "i" and _G.screen():find("File name", 1, true)]],
      timeout = 15000,
      note = "it asks for the file name",
    },
    { expect = [[_G.eq(_G.asked, 0)]], note = "nothing was read from the clipboard yet" },
    { input = "<C-u>harbour at night<CR>", note = "another name, <CR>" },
    { wait = [[_G.lines()[3] ~= "" or _G.loud() ~= ""]], timeout = 15000, note = "the paste has answered" },
    {
      expect = [[_G.eq(_G.loud(), "") and _G.eq(_G.files(), { "harbour at night.png", "hello.png", "photo.png" })]],
      note = "the picture has the typed name",
    },
    {
      expect = [[_G.same_bytes(_G.desk_root .. "/assets/harbour at night.png", _G.clip)]],
      note = "with the bytes of the clipboard",
    },
    { expect = [[_G.eq(_G.lines()[3], "![](assets/harbour%20at%20night.png)")]], note = "the link names it" },
    { lua = [[vim.cmd("stopinsert") _G.asked = 0]], note = "out of the link" },
    { lua = [[vim.api.nvim_win_set_cursor(0, { 4, 0 })]], note = "the next empty line" },
    { input = "1\\iv", note = "the same key again" },
    { wait = [[vim.fn.mode() == "i" and _G.screen():find("File name", 1, true)]], timeout = 15000, note = "it asks" },
    { input = "<Esc><Esc>", note = "<Esc>: no name" },
    { wait = [[_G.noted("cancelled")]], timeout = 15000, note = "cancelled" },
    {
      expect = [[_G.eq(_G.lines()[4], "") and _G.eq(#_G.files(), 3) and _G.eq(_G.asked, 0)]],
      note = "no link, no file, the clipboard was not read",
    },
  },
}
