-- Feature images.display (TESTS/sheets/features.lua), `display.show_on_open` with `lazy = false`: the editor is started
-- with image files, and each is a picture at once. Then what moves windows or repaints their cells: the picture is
-- drawn again inside its own window, and gone from the terminal when its window shows something else. The child has
-- no terminal that draws pictures: what one would get is listed (`_show_on_open_init.lua`). The buffer itself (`:w`,
-- `++bin`, a terminal without pictures) is images-show-on-open.sheet.lua, the bytes for a real terminal
-- images-show-on-open-stream.sheet.lua.
return {
  id = "images.show-on-open-start",
  feature = "images.display",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: nvim <image> shows the picture, and it comes back after a split, a tab, a resize and a float",
  engine = "rpc",
  requires = { { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" } },
  minit = "TESTS/sheets/_show_on_open_init.lua",
  ui = "before-enter",
  sizes = { { rows = 24, cols = 100 } },
  args = {
    "TESTS/sheets/fixtures/hello.png",
    "TESTS/sheets/fixtures/half.jpg",
    "TESTS/sheets/fixtures/half.gif",
    "TESTS/sheets/fixtures/half.webp",
    "TESTS/sheets/fixtures/half.svg",
  },
  steps = {
    { wait = [[_G.shown() == "hello.png"]], timeout = 10000, note = "started with a png: it is drawn" },
    { expect = [[_G.inside(0) and _G.eq(vim.bo.filetype, "images_view")]], note = "in its window" },
    { keys = ":next<CR>", note = "the jpg" },
    { wait = [[_G.shown() == "half.jpg"]], timeout = 5000, note = "drawn, the png gone" },
    { keys = ":next<CR>", note = "the gif" },
    { wait = [[_G.shown() == "half.gif"]], timeout = 5000, note = "drawn" },
    { keys = ":next<CR>", note = "the webp" },
    { wait = [[_G.shown() == "half.webp"]], timeout = 5000, note = "drawn" },
    { keys = ":next<CR>", note = "the svg" },
    { wait = [[_G.shown() == ""]], timeout = 5000, note = "nothing is drawn, the webp is gone" },
    {
      expect = [[_G.lines()[1]:find("<svg", 1, true) ~= nil and _G.eq(vim.bo.buftype, "") and vim.bo.modifiable]],
      note = "it is text to edit",
    },

    { keys = ":first<CR>", note = "back to the png" },
    { wait = [[_G.shown() == "hello.png"]], timeout = 5000, note = "drawn again" },
    { lua = [[_G.pic, _G.wide = vim.api.nvim_get_current_win(), _G.draws[#_G.draws]; _G.events = {}]] },
    { keys = ":leftabove vnew<CR>", note = "a split: an empty buffer on the left, the picture moves to the right" },
    {
      wait = [[_G.events[1] == "clear" and _G.shown() == "hello.png"]],
      timeout = 5000,
      note = "taken away where it was, drawn again",
    },
    { expect = [[_G.inside(_G.pic)]], note = "inside its own half, nothing of it on the neighbour" },
    { lua = [[_G.events = {}]] },
    { keys = ":close<CR>", note = "the neighbour is closed" },
    { wait = [[_G.events[1] == "clear" and _G.shown() == "hello.png"]], timeout = 5000, note = "drawn again" },
    { expect = [[_G.eq(_G.draws[#_G.draws], _G.wide)]], note = "as large as before the split" },

    { lua = [[_G.events = {}]] },
    { keys = ":tabnew<CR>", note = "another tab" },
    { wait = [[vim.deep_equal(_G.events, { "clear" })]], timeout = 5000, note = "the picture is taken away, nothing is drawn" },
    { keys = "gt", note = "back" },
    { wait = [[_G.shown() == "hello.png"]], timeout = 5000, note = "it is there again" },
    { keys = ":tabonly<CR>", note = "the other tab is closed, and with it the line of the tabs" },
    { wait = [[vim.deep_equal(_G.draws[#_G.draws], _G.wide)]], timeout = 5000, note = "where it was at first" },

    { lua = [[_G.events = {}; vim.o.columns = 60]], note = "the terminal gets narrower" },
    {
      wait = [[_G.events[1] == "clear" and _G.shown() == "hello.png" and (pcall(_G.inside, _G.pic))]],
      timeout = 5000,
      note = "drawn again, inside the narrower window",
    },
    { lua = [[vim.o.columns = 100]] },
    { wait = [[vim.deep_equal(_G.draws[#_G.draws], _G.wide)]], timeout = 5000, note = "wide again" },

    {
      lua = [[_G.events = {}
        _G.toast = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, {
          relative = "editor", anchor = "NE", row = 1, col = 100, width = 30, height = 3, style = "minimal",
        })]],
      note = "a notification over the picture",
    },
    { lua = [[vim.api.nvim_win_close(_G.toast, true)]], note = "it closes" },
    {
      wait = [[_G.events[#_G.events - 1] == "clear" and _G.shown() == "hello.png"]],
      timeout = 5000,
      note = "the cells below it are painted again",
    },

    { lua = [[_G.events = {}]] },
    { keys = ":enew<CR>", note = "something else in the window of the picture" },
    { wait = [[vim.deep_equal(_G.events, { "clear" })]], timeout = 5000, note = "nothing of the picture is left" },
    { expect = [[_G.eq(_G.loud(), "")]], note = "nothing was said at warning level" },
  },
  manual = {
    "WezTerm with show_on_open and lazy = false: nvim pic.png looks right, and nothing flickers or stays behind when "
      .. "a split, a tab or a real notification comes and goes",
  },
}
