-- Feature images.ascii-views (TESTS/sheets/features.lua): in a terminal that draws no pictures (the child editor has
-- none) the zen window and the gallery show block characters, sampled by ImageMagick in the background. In zen the
-- keys work as with a real picture: `+` cuts out the middle and paints that. On a runner without magick the stand-in
-- takes the calls and writes no pixels: the sheet then proves the calls and that the failure is said.
return {
  id = "images.ascii-views",
  feature = "images.ascii-views",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: zen and gallery in a terminal without pictures draw block characters",
  engine = "rpc",
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.tools({ magick = {} })
        _G.desk()
        _G.count_pictures()]],
      note = "a note that links two images, images.nvim set up; magick real where installed",
    },
    { lua = [[_G.cursor_on("hello.png")]], note = "the cursor on the link to hello.png" },
    { keys = ":Image zen<CR>", note = ":Image zen" },
    { wait = [[_G.block_rows() > 0 or _G.loud() ~= ""]], timeout = 10000, note = "the blocks, or the failure is said" },
    {
      expect = [[(function()
        if not _G.real.magick then return _G.stand_in_named("magick", "assets/hello.png") end
        return _G.eq(_G.loud(), "") and require("images.zen").is_open() and _G.block_rows() > 10
      end)()]],
      note = "in the large window, not in a small float (with a stand-in: the call named the image)",
    },
    { keys = "+", note = "+" },
    {
      wait = [[not _G.real.magick or (vim.api.nvim_win_get_config(0).title[1][1]:find("×", 1, true) ~= nil and _G.block_rows() > 0)]],
      timeout = 15000,
      note = "a part of it, larger",
    },
    { keys = "<S-Down>", note = "<S-Down>" },
    { wait = [[not _G.real.magick or _G.block_rows() > 0]], timeout = 10000, note = "smaller, still painted" },
    { keys = "q", note = "q" },
    { wait = [[not require("images.zen").is_open()]], timeout = 3000, note = "the window is closed" },

    { keys = ":Image gallery<CR>", note = ":Image gallery" },
    { wait = [[require("images.board").is_open()]], timeout = 3000, note = "a window" },
    {
      wait = [[_G.block_rows() > 0 or _G.written():find("cannot be shown", 1, true) ~= nil]],
      timeout = 15000,
      note = "with the pictures as blocks, or the reason in their tile",
    },
    { expect = [[_G.written():find("hello.png", 1, true) ~= nil]], note = "each with its name" },
    { keys = "l<CR>", note = "l and <CR>: the second one, large" },
    { wait = [[require("images.zen").is_open()]], timeout = 3000, note = "in the zen window" },
    { keys = "q", note = "q" },
    {
      wait = [[not require("images.zen").is_open() and _G.written():find("photo.png", 1, true) ~= nil]],
      timeout = 3000,
      note = "back in the gallery",
    },
    { keys = "q", note = "q" },
    { wait = [[not require("images.board").is_open()]], timeout = 3000, note = "closed" },
    { expect = [[_G.eq(_G.sent, 0)]], note = "nothing was sent to the terminal as a picture" },
  },
  manual = {
    "In a terminal without image support: :Image zen on a photo shows a recognisable picture, and dragging the "
      .. "terminal to another size does not make it flicker",
  },
}
