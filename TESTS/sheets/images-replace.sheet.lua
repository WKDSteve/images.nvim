-- Feature images.replace (TESTS/sheets/features.lua): `:Image replace` writes the picture of the clipboard over an image
-- file and leaves the link alone. The files are the sheet's own, the clipboard is a stand-in (_helpers.lua).
return {
  id = "images.replace",
  feature = "images.replace",
  title = "images.nvim: :Image replace overwrites the image with the clipboard, and only when there is a picture that fits",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  fakes = { "powershell", "pngpaste", "wl-paste", "xclip" },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  _G.tools({ magick = {} })
  _G.desk()
  _G.clipboard_stand_in()
  _G.photo, _G.hello = _G.desk_root .. "/assets/photo.png", _G.desk_root .. "/assets/hello.png"
  _G.old = _G.desk_root .. "/old.png"
  assert(vim.uv.fs_copyfile(_G.photo, _G.old))
  _G.before = _G.lines()]],
      note = "a note that links two images; the clipboard is a stand-in and empty",
    },
    { lua = [[_G.cursor_on("photo.png")]], note = "the cursor on the link to photo.png" },
    { keys = ":Image replace<CR>", note = ":Image replace, no image in the clipboard" },
    { wait = [[_G.loud() ~= ""]], timeout = 15000, note = "it says so" },
    {
      expect = [[_G.eq(_G.asked, 1) and _G.same_bytes(_G.photo, _G.old)]],
      note = "the clipboard was asked once, the image is as it was",
    },
    { lua = [[_G.notes = {} _G.clip = _G.hello]], note = "now the clipboard holds another picture" },
    { keys = ":Image replace<CR>", note = ":Image replace" },
    { wait = [[_G.noted("replaced: ") or _G.loud() ~= ""]], timeout = 15000, note = "it has answered" },
    {
      expect = [[_G.eq(_G.loud(), "") and _G.same_bytes(_G.photo, _G.hello)]],
      note = "photo.png holds the picture of the clipboard",
    },
    { expect = [[_G.eq(_G.lines(), _G.before)]], note = "the link is untouched" },
    {
      expect = [[_G.eq(vim.fn.readdir(_G.desk_root .. "/assets"), { "hello.png", "photo.png" })]],
      note = "no other file was left beside it",
    },
    {
      lua = [[if _G.real.magick then _G.magick({ _G.old, _G.desk_root .. "/assets/shot.jpg" })
  else _G.write(_G.desk_root, "assets/shot.jpg") end
  _G.jpg = vim.fn.readblob(_G.desk_root .. "/assets/shot.jpg")
  _G.notes = {}]],
      note = "a JPEG beside them",
    },
    { keys = ":Image replace assets/shot.jpg<CR>", note = ":Image replace with a path, the file is a JPEG" },
    {
      wait = [[_G.noted("replaced: ") or _G.loud() ~= "" or #_G.stand_in_calls("magick") >= 1]],
      timeout = 20000,
      note = "it has answered",
    },
    {
      expect = [[(function()
  if not _G.real.magick then return true end -- the stand-in only takes the call
  return _G.eq(_G.loud(), "") and _G.eq(_G.picture(_G.desk_root .. "/assets/shot.jpg"), "JPEG 160x48")
end)()]],
      note = "the picture was converted: the file is still a JPEG, and holds the new picture",
    },
    {
      lua = [[_G.write(_G.desk_root, "assets/plan.svg", { "<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'/>" })
  _G.svg = vim.fn.readblob(_G.desk_root .. "/assets/plan.svg")
  _G.notes, _G.asked = {}, 0]],
      note = "a drawing beside them",
    },
    { keys = ":Image replace assets/plan.svg<CR>", note = ":Image replace on the SVG" },
    { wait = [[_G.loud() ~= ""]], timeout = 15000, note = "it is refused" },
    {
      expect = [[_G.eq(_G.asked, 0) and vim.fn.readblob(_G.desk_root .. "/assets/plan.svg") == _G.svg]],
      note = "the clipboard was not even read, the drawing is as it was",
    },
  },
}
