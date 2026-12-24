-- Under $TMUX images.nvim wraps the OSC 1337 image in tmux's
-- passthrough envelope (ESC P tmux; ... ESC \, inner escapes doubled), its cursor move inside it. The
-- editor runs in no tmux: the sheet sets $TMUX, which is all lib.nvim looks at. ConPTY drops DCS, so on Windows the
-- stream never carries it: a skip with the reason, never a pass. A real tmux with and without allow-passthrough:
-- images.osc1337-passthrough-on and -off. No `feature`: a sheet that can skip must not count against the catalog.
return {
  id = "images.osc1337-tmux",
  title = "images.nvim: under tmux the OSC 1337 image goes out in the passthrough envelope",
  engine = "pty",
  requires = {
    { lua = [[vim.fn.has("win32") == 0]], reason = "ConPTY drops the DCS envelope of tmux" },
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" },
  },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[vim.env.TMUX = "/tmp/tmux-1000/default,4242,0"
        local path = vim.fn.tempname() .. ".png"
        local fh = assert(io.open(path, "wb"))
        fh:write("\137PNG\r\n\26\nbytes of a tiny image")
        fh:close()
        assert(require("images.terminal").draw(path, 3, 7, 10, 4))]],
      note = "inside a (stand-in) tmux, draw at row 3, column 7",
    },
    {
      stream = [[\ePtmux;\e\e[s\e\e[?7l\e\e[3;7H\e\e]1337;File=inline=1;size=29;]],
      note = "the position and the payload sit in the envelope",
    },
  },
}
