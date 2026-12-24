-- Feature images.display (TESTS/sheets/features.lua): the OSC 1337 image as a terminal gets it. A pty sheet
-- (testing.nvim, docs/SHEETS.md "Pty sheets") sees the byte stream the TUI writes, which no screen grid shows: the
-- sequence must come, in the cell the draw positioned it. ConPTY passes OSC 1337 on, so this one runs on Windows too.
-- The same editor under $TMUX (a stand-in variable, no real tmux) must put it in the passthrough envelope; ConPTY
-- drops DCS, so that case is a skip on Windows (the sheet images-osc1337-tmux). Whether a real tmux unpacks the
-- envelope is read back by TESTS/pty_osc1337_spec.lua.
return {
  id = "images.osc1337-stream",
  feature = "images.display",
  title = "images.nvim: an image is drawn as OSC 1337 in the cell it was positioned at",
  engine = "pty",
  requires = { { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" } },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[local png = "\137PNG\r\n\26\nbytes of a tiny image"
        local path = vim.fn.tempname() .. ".png"
        local fh = assert(io.open(path, "wb"))
        fh:write(png)
        fh:close()
        vim.g.probe_png = path
        vim.g.probe_size = #png]],
      note = "a tiny file to draw",
    },
    {
      lua = [[assert(require("images.terminal").draw(vim.g.probe_png, 3, 7, 10, 4))]],
      note = "draw it at row 3, column 7, 10x4 cells",
    },
    {
      stream = [[\e]1337;File=inline=1;size=29;width=10;height=4;preserveAspectRatio=1:]],
      row = 3,
      col = 7,
      note = "the OSC 1337 image sequence arrives, for the cell (3, 7)",
    },
  },
  manual = {
    "In WezTerm or iTerm2: :Image shows the picture (a terminal that draws images)",
  },
}
