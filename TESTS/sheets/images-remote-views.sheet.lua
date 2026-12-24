-- Feature images.remote-views (TESTS/sheets/features.lua): a picture from the net in the gallery and in the zen
-- window is its address until <CR> on it asks for it. Opening the gallery, moving through it and turning pages in zen
-- send no request; the server counts. It runs inside the child editor on 127.0.0.1 (so `allow_private_hosts`) and the
-- real curl fetches from it, nothing leaves the machine. The child has no terminal that draws pictures: the bytes for
-- the terminal are counted, not sent.
return {
  id = "images.remote-views",
  feature = "images.remote-views",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: gallery and zen show a picture from the net as its address, and load it on <CR> only",
  engine = "rpc",
  requires = { { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" } },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.desk({ display = { assume_supported = true, remote = { enabled = true, allow_private_hosts = true } } })
        _G.count_pictures()
        _G.serve()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, {
          "![hello](assets/hello.png)",
          "![one](http://127.0.0.1:" .. _G.port .. "/hello.png?token=first)",
          "![two](http://127.0.0.1:" .. _G.port .. "/hello.png?token=second)",
          "![gone](http://127.0.0.1:" .. _G.port .. "/missing.png)",
        })
        vim.cmd("silent write")]],
      note = "a note with one picture on disk and three from a server on 127.0.0.1, the last of them missing there",
    },

    { keys = ":Image gallery<CR>", note = ":Image gallery" },
    { wait = [[require("images.board").is_open() and _G.sent > 0]], timeout = 10000, note = "a window, the file is drawn" },
    {
      expect = [[_G.written():find("/hello.png?…", 1, true) ~= nil and _G.written():find("<CR> loads it", 1, true) ~= nil]],
      note = "the others are their address, with the key",
    },
    { expect = [[_G.written():find("token", 1, true) == nil]], note = "... without what is behind the ?" },
    { keys = "ljhkllh", note = "through all tiles" },
    { expect = [[_G.eq(_G.requests, {})]], note = "the server was not asked" },
    { lua = [[_G.sent = 0]], note = "from here on the pictures sent are counted anew" },
    { keys = "<CR>", note = "<CR> on the second picture" },
    { wait = [[_G.sent > 0 or _G.loud() ~= ""]], timeout = 15000, note = "it is loaded and drawn" },
    { expect = [[_G.eq(_G.requests, { "/hello.png?token=first" }) and _G.eq(_G.sent, 1)]], note = "one request, one drawing" },
    { keys = "jl<CR>", note = "<CR> on the one the server lacks" },
    { wait = [[_G.written():find("tries again", 1, true) ~= nil]], timeout = 15000, note = "its tile says so" },
    { expect = [[_G.eq(#_G.requests, 2) and _G.eq(_G.loud(), "")]], note = "one more request, no message beside the tile" },
    { keys = "q", note = "q" },
    { wait = [[not require("images.board").is_open()]], timeout = 3000, note = "the gallery is closed" },

    { lua = [[_G.cursor_on("hello.png"); _G.requests = {}; _G.sent = 0]], note = "the cursor on the picture on disk" },
    { keys = ":Image zen<CR>", note = ":Image zen" },
    { wait = [[require("images.zen").is_open() and _G.sent > 0]], timeout = 10000, note = "it is shown" },
    { keys = "nn", note = "n n: on to the third picture" },
    { wait = [[_G.written():find("<CR> loads it", 1, true) ~= nil]], timeout = 3000, note = "its address stands there" },
    { keys = "nnnnpp2n3n3p", note = "round and back" },
    { wait = [[_G.written():find("<CR> loads it", 1, true) ~= nil]], timeout = 3000, note = "the same place again" },
    { expect = [[_G.eq(_G.requests, {})]], note = "the server was not asked" },
    { lua = [[_G.sent = 0]], note = "from here on the pictures sent are counted anew" },
    { keys = "<CR>", note = "<CR>" },
    { wait = [[_G.sent > 0 or _G.loud() ~= ""]], timeout = 15000, note = "loaded and drawn" },
    {
      expect = [[_G.eq(_G.requests, { "/hello.png?token=second" }) and _G.eq(_G.loud(), "")]],
      note = "one request, for this one",
    },
    { expect = [[_G.eq(_G.written(), "")]], note = "the text is gone" },
    { keys = "q", note = "q" },
    { wait = [[not require("images.zen").is_open()]], timeout = 3000, note = "the window is closed" },
  },
  manual = {
    "In WezTerm: :Image gallery on a document with files and https pictures; <CR> on an address fills its tile and "
      .. "leaves the other pictures standing, h j k l move the marked name without a picture vanishing",
    "In WezTerm: n and p in the zen window leave nothing of the picture before",
  },
}
