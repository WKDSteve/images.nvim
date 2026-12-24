-- In a real tmux with `allow-passthrough on` the OSC 1337 image reaches the terminal outside: the stream is what tmux
-- writes there, so the envelope of images.osc1337-tmux must be gone and its inner escapes single again. No `feature`:
-- a sheet that can skip (Windows, no tmux, tmux before 3.3) must not count against the catalog.
-- Where the image lands is not checked: tmux hands it on at the cursor of the terminal, not at that of the pane, and the
-- cursor move of the draw stands outside the envelope (tmux 3.4: drawn for row 3, column 7, it came out elsewhere).
return {
  id = "images.osc1337-passthrough-on",
  title = "images.nvim: a real tmux with allow-passthrough on hands the OSC 1337 image to the terminal",
  engine = "pty",
  requires = { { lua = [[vim.fn.has("win32") == 0]], reason = "ConPTY drops the DCS envelope of tmux" } },
  tmux = { allow_passthrough = true },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    { expect = [[vim.trim(vim.fn.system({ "tmux", "show", "-gv", "allow-passthrough" })) == "on"]] },
    {
      lua = [[local path = vim.fn.tempname() .. ".png"
        local fh = assert(io.open(path, "wb"))
        fh:write("\137PNG\r\n\26\nbytes of a tiny image")
        fh:close()
        assert(require("images.terminal").draw(path, 3, 7, 10, 4))]],
      note = "inside a real tmux, draw at row 3, column 7",
    },
    {
      stream = [[\e]1337;File=inline=1;size=29;width=10;height=4;preserveAspectRatio=1:iVBORw0KGgpieXRlcyBvZiBhIHRpbnkgaW1hZ2U=\a]],
      timeout = 10000,
      note = "the whole sequence arrives, unwrapped",
    },
    { stream = [[\ePtmux;]], absent = true, note = "and nothing of the envelope" },
  },
}
