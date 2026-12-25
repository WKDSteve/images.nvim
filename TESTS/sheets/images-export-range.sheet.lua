-- Feature images.export (TESTS/sheets/features.lua): `:'<,'>Image export --out=` writes the images linked in the marked
-- lines as one PDF. magick is real where it is installed, otherwise the sheet reads what it was asked for.
return {
  id = "images.export-range",
  feature = "images.export",
  title = "images.nvim: the images of the marked lines become one PDF, a page each, in the order of the links",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  -- a policy.xml that forbids PDF (older Debian and Ubuntu) counts as no ImageMagick
  _G.tools({ magick = { usable = function()
    local pdf = vim.fn.tempname() .. ".pdf"
    return pcall(_G.magick, { "-size", "4x4", "xc:white", pdf }) and vim.uv.fs_stat(pdf) ~= nil
  end } })
  _G.desk()
  local root = _G.desk_root
  assert(vim.uv.fs_copyfile(root .. "/assets/hello.png", root .. "/assets/last.png"))
  if _G.real.magick then _G.magick({ root .. "/assets/hello.png", "-resize", "50%", root .. "/assets/half.png" })
  else assert(vim.uv.fs_copyfile(root .. "/assets/hello.png", root .. "/assets/half.png")) end
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "# Notes", "![b](assets/hello.png)", "text", "![a](assets/half.png)", "![c](assets/last.png)" })
  ---the sizes of the pages of a PDF, in the order they stand in the file
  function _G.pages(path)
    local fd = assert(io.open(path, "rb"))
    local text = fd:read("*a")
    fd:close()
    local sizes = {}
    for w, h in text:gmatch("/MediaBox%s*%[%s*0%s+0%s+(%d+)[%d.]*%s+(%d+)") do sizes[#sizes + 1] = w .. "x" .. h end
    return sizes
  end]],
      note = "a note that links three images; magick real where installed",
    },
    { lua = [[vim.api.nvim_win_set_cursor(0, { 2, 0 })]], note = "the cursor on the first link" },
    { keys = "Vjj:Image export --out=both.pdf<CR>", note = "the first two links marked, :'<,'>Image export --out=both.pdf" },
    {
      wait = [[_G.real.magick and (_G.noted("exported ") or _G.loud() ~= "") or #_G.stand_in_calls("magick") >= 1]],
      timeout = 20000,
      note = "the export has answered",
    },
    {
      expect = [[(function()
  if not _G.real.magick then
    return _G.stand_in_named("magick", "hello.png") and _G.stand_in_named("magick", "half.png")
      and not _G.stand_in_named("magick", "last.png")
  end
  return _G.eq(_G.loud(), "") and _G.eq(_G.picture(_G.desk_root .. "/both.pdf"), "PDF")
    and _G.eq(_G.pages(_G.desk_root .. "/both.pdf"), { "160x48", "80x24" })
end)()]],
      note = "one PDF with two pages in the order of the links; the third picture is not in it",
    },
    {
      expect = [[_G.eq(_G.lines()[2], "![b](assets/hello.png)") and _G.eq(vim.fn.globpath(_G.desk_root .. "/assets", "*.pdf"), "")]],
      note = "the note is as it was, no other PDF was written",
    },
    { lua = [[vim.api.nvim_win_set_cursor(0, { 3, 0 }) _G.notes = {}]], note = "the cursor on the line without a link" },
    { keys = "V:Image export --out=none.pdf<CR>", note = "only that line marked" },
    { wait = [[_G.noted("no local images in this range")]], timeout = 15000, note = "it says there is none" },
    { expect = [[_G.eq(vim.fn.filereadable(_G.desk_root .. "/none.pdf"), 0)]], note = "and writes nothing" },
  },
}
