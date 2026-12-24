-- In a real tmux with `allow-passthrough off` (its default) the OSC 1337 image does not reach the terminal outside: tmux
-- swallows the envelope whole. The counterpart of images.osc1337-passthrough-on. The text drawn after the image is the
-- proof that the stream was read far enough. No `feature`: see there.
return {
  id = "images.osc1337-passthrough-off",
  title = "images.nvim: a real tmux with allow-passthrough off keeps the OSC 1337 image from the terminal",
  engine = "pty",
  requires = {
    { lua = [[vim.fn.has("win32") == 0]], reason = "ConPTY drops the DCS envelope of tmux" },
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" },
  },
  tmux = { allow_passthrough = false },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    { expect = [[vim.trim(vim.fn.system({ "tmux", "show", "-gv", "allow-passthrough" })) == "off"]] },
    {
      lua = [[local path = vim.fn.tempname() .. ".png"
        local fh = assert(io.open(path, "wb"))
        fh:write("\137PNG\r\n\26\nbytes of a tiny image")
        fh:close()
        assert(require("images.terminal").draw(path, 3, 7, 10, 4))]],
      note = "inside a real tmux, draw at row 3, column 7",
    },
    { lua = [[vim.api.nvim_buf_set_lines(0, 0, -1, false, { "after the image" })]] },
    { see = "after the image" },
    { stream = [[]1337;File=]], absent = true, note = "no image, wrapped or not" },
    { stream = [[\ePtmux;]], absent = true, note = "and no envelope either" },
  },
}
