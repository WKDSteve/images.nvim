-- `display.show_on_open` as a terminal gets it: a pty sheet reads the bytes the terminal UI writes. A picture lives in
-- cells Neovim does not know about, so only a cleared screen (`\e[2J`) removes it: that must come when the picture's
-- window goes, and the picture again, in the cell of its window, when it is back. What makes images.nvim draw at all is
-- images-show-on-open-start.sheet.lua. No `feature`: ConPTY writes its own bytes for a cleared screen, so this one is
-- a skip on Windows.
return {
  id = "images.show-on-open-stream",
  title = "images.nvim: an opened picture is cleared off the terminal with its window and sent again when it is back",
  engine = "pty",
  requires = {
    { lua = [[vim.fn.has("win32") == 0]], reason = "ConPTY clears the screen in its own way" },
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" },
  },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[_G.pic = vim.fn.getcwd() .. "/TESTS/sheets/fixtures/hello.png"
        require("images").setup({
          deps_popup = false,
          display = { terminal_probe = false, assume_supported = true, show_on_open = true },
        })]],
      note = "images.nvim with show_on_open",
    },
    { lua = [[vim.schedule(function() vim.cmd.edit(vim.fn.fnameescape(_G.pic)) end)]], note = "a png is opened" },
    {
      stream = [[\e]1337;File=inline=1;size=650;]],
      row = 8,
      col = 2,
      timeout = 5000,
      note = "it is sent, in the middle of the window",
    },
    { keys = ":tabnew<CR>", note = "another tab" },
    { stream = [[\e[2J]], timeout = 5000, note = "the screen is cleared" },
    { stream = [[\e]1337;File=]], absent = true, timeout = 1000, note = "no picture is sent" },
    { keys = "gt", note = "back" },
    { stream = [[\e]1337;File=inline=1;size=650;]], row = 8, col = 2, timeout = 5000, note = "sent again, below the tabs" },
    { keys = ":tabonly | leftabove vnew<CR>", note = "a split, an empty buffer on the left" },
    { stream = [[\e[2J]], timeout = 5000, note = "the screen is cleared" },
    {
      stream = [[\e]1337;File=inline=1;size=650;]],
      row = 11,
      col = 53,
      timeout = 5000,
      note = "sent again, for the right half",
    },
    { keys = ":wincmd l | enew<CR>", note = "something else in the window of the picture" },
    { stream = [[\e[2J]], timeout = 5000, note = "the screen is cleared" },
    { stream = [[\e]1337;File=]], absent = true, timeout = 1000, note = "no picture is left" },
  },
}
