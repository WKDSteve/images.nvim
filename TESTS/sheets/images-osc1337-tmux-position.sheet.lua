-- Where an image lands in a real tmux: at the cell of the outer terminal that shows the pane's cell (3, 7), whatever
-- the layout. A `#` stands in that cell; `cell` reads where the terminal shows it, `stream` where the image goes out:
-- both must name the same place. Each draw has a file of another size, so a step cannot find an earlier image.
-- No `feature`: a sheet that can skip (Windows, no tmux, tmux before 3.3) must not count against the catalog.
return {
  id = "images.osc1337-tmux-position",
  title = "images.nvim: in a real tmux the image goes to the cell of the pane, split and with a status line",
  engine = "pty",
  requires = {
    { lua = [[vim.fn.has("win32") == 0]], reason = "ConPTY drops the DCS envelope of tmux" },
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" },
  },
  tmux = { allow_passthrough = true },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[function _G.tmux(...)
          local res = vim.system({ "tmux", ... }, { text = true }):wait(5000)
          assert(res.code == 0, res.stderr)
        end
        function _G.draw(size)
          local path = vim.fn.tempname() .. ".png"
          local fh = assert(io.open(path, "wb"))
          fh:write(("x"):rep(size))
          fh:close()
          assert(require("images.terminal").draw(path, 3, 7, 10, 4))
        end
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "", "", "      # here", "", "", "last" })
        vim.api.nvim_win_set_cursor(0, { 6, 0 })
        -- Neovim 0.13 asks a terminal that attaches later for its colours, with a DCS that tmux 3.4 takes for a sixel
        -- image (a line of its own text, the screen scrolls). Draw the screen again after it.
        vim.cmd.mode()]],
      note = "a mark in the cell (3, 7), the cursor elsewhere",
    },
    { cell = "#", row = 3, col = 7, timeout = 5000, note = "one pane: the pane's cell (3, 7) is here" },
    { lua = [[_G.draw(31)]] },
    { stream = [[\e]1337;File=inline=1;size=31;]], row = 3, col = 7, timeout = 5000, note = "one pane: and so is the image" },
    { lua = [[_G.tmux("split-window", "-dhb", "-l", "30", "sleep 600")]] },
    { wait = [[vim.o.columns == 69]], timeout = 5000 },
    { cell = "#", row = 3, col = 38, timeout = 5000, note = "split, the right half: the pane's cell (3, 7) is here" },
    { lua = [[_G.draw(32)]] },
    {
      stream = [[\e]1337;File=inline=1;size=32;]],
      row = 3,
      col = 38,
      timeout = 5000,
      note = "split, the right half: and so is the image",
    },
    { lua = [[_G.tmux("kill-pane", "-a")]] },
    { wait = [[vim.o.columns == 100]], timeout = 5000 },
    { lua = [[_G.tmux("split-window", "-dh", "-l", "30", "sleep 600")]] },
    { wait = [[vim.o.columns == 69]], timeout = 5000 },
    { cell = "#", row = 3, col = 7, timeout = 5000, note = "split, the left half: the pane's cell (3, 7) is here" },
    { lua = [[_G.draw(33)]] },
    {
      stream = [[\e]1337;File=inline=1;size=33;]],
      row = 3,
      col = 7,
      timeout = 5000,
      note = "split, the left half: and so is the image",
    },
    { lua = [[_G.tmux("kill-pane", "-a")]] },
    { wait = [[vim.o.columns == 100]], timeout = 5000 },
    { lua = [[_G.tmux("split-window", "-dvb", "-l", "10", "sleep 600")]] },
    { wait = [[vim.o.lines == 19]], timeout = 5000 },
    { cell = "#", row = 14, col = 7, timeout = 5000, note = "split, the lower half: the pane's cell (3, 7) is here" },
    { lua = [[_G.draw(34)]] },
    {
      stream = [[\e]1337;File=inline=1;size=34;]],
      row = 14,
      col = 7,
      timeout = 5000,
      note = "split, the lower half: and so is the image",
    },
    { lua = [[_G.tmux("kill-pane", "-a")]] },
    { wait = [[vim.o.lines == 30]], timeout = 5000 },
    { lua = [[_G.tmux("set", "-g", "status", "on")]] },
    { wait = [[vim.o.lines == 29]], timeout = 5000 },
    { lua = [[_G.tmux("split-window", "-dvb", "-l", "10", "sleep 600")]] },
    { wait = [[vim.o.lines == 18]], timeout = 5000 },
    { cell = "#", row = 14, col = 7, timeout = 5000, note = "the status line at the bottom: the pane's cell (3, 7) is here" },
    { lua = [[_G.draw(35)]] },
    {
      stream = [[\e]1337;File=inline=1;size=35;]],
      row = 14,
      col = 7,
      timeout = 5000,
      note = "the status line at the bottom: and so is the image",
    },
    { lua = [[_G.tmux("kill-pane", "-a")]] },
    { wait = [[vim.o.lines == 29]], timeout = 5000 },
    { lua = [[_G.tmux("set", "-g", "status-position", "top")]] },
    { wait = [[true]], timeout = 5000 },
    { lua = [[require("images.tmux_origin").reset()]], note = "the pane moved and kept its size, no event tells" },
    { cell = "#", row = 4, col = 7, timeout = 5000, note = "the status line at the top: the pane's cell (3, 7) is here" },
    { lua = [[_G.draw(36)]] },
    {
      stream = [[\e]1337;File=inline=1;size=36;]],
      row = 4,
      col = 7,
      timeout = 5000,
      note = "the status line at the top: and so is the image",
    },
    { lua = [[_G.tmux("set", "-g", "status", "2")]] },
    { wait = [[vim.o.lines == 28]], timeout = 5000 },
    { cell = "#", row = 5, col = 7, timeout = 5000, note = "a status line of two rows: the pane's cell (3, 7) is here" },
    { lua = [[_G.draw(37)]] },
    {
      stream = [[\e]1337;File=inline=1;size=37;]],
      row = 5,
      col = 7,
      timeout = 5000,
      note = "a status line of two rows: and so is the image",
    },
    { lua = [[_G.tmux("split-window", "-dhb", "-l", "30", "sleep 600")]] },
    { wait = [[vim.o.columns == 69]], timeout = 5000 },
    {
      cell = "#",
      row = 5,
      col = 38,
      timeout = 5000,
      note = "below the status line, the right half: the pane's cell (3, 7) is here",
    },
    { lua = [[_G.draw(38)]] },
    {
      stream = [[\e]1337;File=inline=1;size=38;]],
      row = 5,
      col = 38,
      timeout = 5000,
      note = "below the status line, the right half: and so is the image",
    },
    { stream = [[\a\e[?7h\e[u]], note = "the terminal's cursor goes back to where tmux left it" },
    { lua = [[vim.api.nvim_buf_set_lines(0, 3, 4, false, { "      + drawn after" })]] },
    { cell = "+ drawn after", row = 6, col = 38, note = "what tmux draws next stands right" },
  },
  manual = {
    "In WezTerm inside tmux (allow-passthrough on), window split left/right: :Image shows the picture in the pane of Neovim, and typing after it leaves nothing displaced",
  },
}
