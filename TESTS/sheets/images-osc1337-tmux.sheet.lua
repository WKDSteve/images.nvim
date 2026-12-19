-- Feature images.display (TESTS/sheets/features.lua): under $TMUX images.nvim wraps the OSC 1337 image in tmux's
-- passthrough envelope (ESC P tmux; ... ESC \, inner escapes doubled), the cursor move around it stays plain. The
-- editor runs in no tmux: the sheet sets $TMUX, which is all lib.nvim looks at. ConPTY drops DCS, so on Windows the
-- stream never carries it: a skip with the reason, never a pass. A real tmux with and without allow-passthrough is
-- read back by TESTS/pty_osc1337_spec.lua (Linux, or WSL2).
return {
  id = "images.osc1337-tmux",
  feature = "images.display",
  title = "images.nvim: under tmux the OSC 1337 image goes out in the passthrough envelope",
  engine = "pty",
  requires = { { lua = [[vim.fn.has("win32") == 0]], reason = "ConPTY drops the DCS envelope of tmux" } },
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
      stream = [[\ePtmux;\e\e]1337;File=inline=1;size=29;]],
      note = "the payload sits in the envelope",
    },
  },
}
