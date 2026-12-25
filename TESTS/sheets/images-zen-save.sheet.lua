-- Feature images.zen-save (TESTS/sheets/features.lua): in the zen window `gs` saves the part on screen beside the
-- original and `gy` copies it. The clipboard of the machine is not touched: the copy of lib.nvim is a stand-in.
return {
  id = "images.zen-save",
  feature = "images.zen-save",
  title = "images.nvim: gs in the zen window saves the part on screen without overwriting anything, gy copies it",
  engine = "rpc",
  sizes = { { rows = 30, cols = 100 } },
  requires = {
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" },
    { lua = [[require("images.proc").has_magick()]], reason = "ImageMagick is not installed" },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  _G.copied = {}
  package.loaded["lib.nvim.cross.copy_image_to_clipboard"] = function(path, done)
    local kept = vim.fn.tempname() .. ".png"
    vim.uv.fs_copyfile(path, kept)
    _G.copied[#_G.copied + 1] = { path = path, kept = kept }
    done(true)
  end
  _G.desk({ display = { assume_supported = true } })
  _G.count_pictures()
  _G.hello = _G.desk_root .. "/assets/hello.png"
  _G.magick({ _G.hello, "-resize", "400%", _G.hello })
  _G.whole = vim.fn.readblob(_G.hello)
  ---the crops beside the original, sorted
  function _G.crops()
    return vim.tbl_filter(function(n) return n:find("crop", 1, true) ~= nil end, vim.fn.readdir(_G.desk_root .. "/assets"))
  end
  ---whether `path` is the part `name` says it is, pixel for pixel
  function _G.is_part(path, name)
    local x, y, w, h = name:match("^hello%.crop%-(%d+)%-(%d+)%-(%d+)x(%d+)")
    if not x then error(name .. " names no part", 0) end
    local geometry = ("%sx%s+%s+%s"):format(w, h, x, y)
    local want = _G.magick({ _G.hello, "-crop", geometry, "+repage", "-background", "white", "-flatten", "-depth", "8", "rgb:-" })
    return _G.eq(_G.picture(path), ("PNG %sx%s"):format(w, h)) and _G.eq(_G.rgb(path) == want, true)
  end]],
      note = "a note that links hello.png (640x192); the copy to the clipboard only takes notes of the file",
    },
    { lua = [[_G.cursor_on("hello.png")]], note = "the cursor on the link to hello.png" },
    { keys = ":Image zen<CR>", note = ":Image zen" },
    { wait = [[require("images.zen").is_open() and _G.sent > 0]], timeout = 15000, note = "the zen window shows the picture" },
    { keys = "gs", note = "gs with the whole picture on screen" },
    { expect = [[_G.noted("this is the whole original") and _G.eq(_G.crops(), {})]], note = "nothing to save, it says so" },
    { keys = "gy", note = "gy with the whole picture on screen" },
    { wait = [[#_G.copied == 1 or _G.loud() ~= ""]], timeout = 15000, note = "it is copied" },
    {
      expect = [[_G.eq(vim.fs.normalize(_G.copied[1].path), vim.fs.normalize(_G.hello))]],
      note = "the original file itself went to the clipboard",
    },
    { lua = [[_G.sent = 0]], note = "from here on the pictures sent are counted anew" },
    { keys = "+", note = "+: a part, larger" },
    {
      wait = [[_G.sent > 0 or _G.loud() ~= ""]],
      timeout = 15000,
      note = "the part is on screen",
    },
    { keys = "gs", note = "gs" },
    {
      wait = [[_G.noted("saved ") or _G.loud() ~= ""]],
      timeout = 15000,
      note = "it has answered",
    },
    {
      expect = [[(function()
  return _G.eq(_G.loud(), "") and _G.eq(#_G.crops(), 1) and _G.is_part(_G.desk_root .. "/assets/" .. _G.crops()[1], _G.crops()[1])
end)()]],
      note = "one PNG beside the original, named after the part and with exactly its pixels",
    },
    {
      lua = [[_G.notes = {} _G.first = vim.fn.readblob(_G.desk_root .. "/assets/" .. _G.crops()[1])]],
      note = "its bytes are remembered",
    },
    { keys = "gs", note = "gs once more" },
    {
      wait = [[_G.noted("saved ") or _G.loud() ~= ""]],
      timeout = 15000,
      note = "it has answered",
    },
    {
      expect = [[(function()
  local got = _G.crops()
  local plain = got[1]:find("-2.png", 1, true) and got[2] or got[1]
  return _G.eq(#got, 2) and _G.eq(vim.tbl_contains(got, (plain:gsub("%.png$", "-2.png"))), true)
    and _G.eq(vim.fn.readblob(_G.desk_root .. "/assets/" .. plain) == _G.first, true)
end)()]],
      note = "a second file with -2, the first is as it was",
    },
    { keys = "gy", note = "gy" },
    {
      wait = [[#_G.copied == 2 or _G.loud() ~= ""]],
      timeout = 15000,
      note = "it has answered",
    },
    {
      expect = [[_G.is_part(_G.copied[2].kept, _G.crops()[1])]],
      note = "the part went to the clipboard, pixel for pixel",
    },
    {
      expect = [[_G.eq(#_G.crops(), 2) and _G.eq(vim.fn.readblob(_G.hello) == _G.whole, true)]],
      note = "no further file beside the original, and the original is as it was",
    },
    { keys = "q", note = "q" },
    { wait = [[not require("images.zen").is_open()]], timeout = 15000, note = "the zen window is closed" },
  },
  manual = {
    "Once per system: after gy the picture can be pasted into another program",
  },
}
