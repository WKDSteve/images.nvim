-- Feature images.display (TESTS/sheets/features.lua), `display.show_on_open`: an image file opened as a file is
-- shown as a picture instead of its bytes. The picture itself needs a terminal that draws images, which the
-- headless child has not; what this sheet checks is the editor's part: the buffer that stands in for the file,
-- that the file cannot be written through it, that `:edit ++bin` still gives the bytes, that an svg stays text, and
-- that the picture buffer keeps its file through a split and a tab change.
return {
  id = "images.show-on-open",
  feature = "images.display",
  title = "images.nvim: with display.show_on_open an opened png is a picture buffer, :w is refused, ++bin gives the bytes",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.dir = vim.fs.normalize(assert(vim.uv.fs_realpath((function()
          local d = vim.fn.tempname()
          vim.fn.mkdir(d, "p")
          return d
        end)())))
        _G.png = _G.write(_G.dir, "pic.png")
        _G.svg = _G.write(_G.dir, "pic.svg", { "<svg xmlns='http://www.w3.org/2000/svg'/>" })
        _G.bytes = (function()
          local f = assert(io.open(_G.png, "rb"))
          local b = f:read("*a")
          f:close()
          return b
        end)()
        require("images").setup({ deps_popup = false, display = { terminal_probe = false, show_on_open = true } })
        _G.view = require("images.buffer_view")]],
      note = "images.nvim with show_on_open, a png and an svg in a temp folder",
    },
    { lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.png))]], note = "open the png as a file" },
    {
      expect = [[_G.eq(_G.view.file_of(0), vim.fs.normalize(vim.api.nvim_buf_get_name(0)))]],
      note = "the buffer is a picture buffer of that file",
    },
    {
      expect = [[vim.bo.buftype == "nofile" and not vim.bo.modifiable and vim.bo.filetype == "images_view"]],
      note = "not modifiable, no file behind it, its own filetype",
    },
    { expect = [[table.concat(_G.lines(), "\n"):find("1x1 px", 1, true) ~= nil]], note = "it says what the file is" },
    { expect = [[table.concat(_G.lines(), "\n"):find("PNG", 1, true) == nil]], note = "and holds no bytes" },
    {
      expect = [[(function()
        for _, cmd in ipairs({ "write", "write!" }) do
          local ok, err = pcall(vim.cmd, cmd)
          if ok then error(":" .. cmd .. " went through", 0) end
          if not tostring(err):find("E382", 1, true) then error(tostring(err), 0) end
        end
        return true
      end)()]],
      note = ":w and :w! are refused (E382: the buffer has no file to write)",
    },
    {
      expect = [[(function()
        local f = assert(io.open(_G.png, "rb"))
        local b = f:read("*a")
        f:close()
        return _G.eq(b, _G.bytes)
      end)()]],
      note = "the file on disk is untouched",
    },
    { lua = [[vim.cmd("split")]], note = "a split of the picture" },
    {
      expect = [[_G.view.file_of(vim.api.nvim_win_get_buf(vim.fn.win_getid(1))) ~= nil and _G.view.file_of(0) ~= nil]],
      note = "both windows show the picture buffer",
    },
    { lua = [[vim.cmd("tabnew | tabprevious")]], note = "away to another tab and back" },
    { expect = [[_G.view.file_of(0) ~= nil]], note = "the picture buffer is still the picture buffer" },
    { lua = [[vim.cmd("only")]] },
    { lua = [[vim.cmd("edit ++bin " .. vim.fn.fnameescape(_G.png))]], note = ":edit ++bin" },
    {
      expect = [[_G.view.file_of(0) == nil and vim.bo.buftype == "" and table.concat(_G.lines(), "\n"):find("PNG", 1, true) ~= nil]],
      note = "the bytes come instead",
    },
    { lua = [[vim.cmd.edit(vim.fn.fnameescape(_G.svg))]], note = "open the svg" },
    {
      expect = [[_G.view.file_of(0) == nil and table.concat(_G.lines(), "\n"):find("<svg", 1, true) ~= nil]],
      note = "an svg stays text",
    },
  },
  judge = { "the description text of the picture buffer reads well in the editor" },
}
