-- TESTS/calibrate_close_spec.lua — a calibration whose window is closed without its own keys.
--
-- Nothing is drawn: the terminal functions are replaced.

---@param H table harness from TESTS/harness.lua
return function(H)
  local calibrate, terminal = require("images.calibrate"), require("images.terminal")
  require("images.config").setup({ display = { assume_supported = true } })
  local real_draw, real_clear, real_available = terminal.draw, terminal.clear, terminal.available
  local card, clears = nil, 0
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.draw = function(file)
    card = file
    return true
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.clear = function()
    clears = clears + 1
  end

  local passed, failure = pcall(function()
    vim.o.columns, vim.o.lines = 120, 40
    local before = vim.api.nvim_get_current_win()
    H.ok(calibrate.run(), "calibration starts")
    vim.wait(50)
    H.ok(card and vim.uv.fs_stat(card), "the test card is on disk")
    clears = 0
    vim.cmd("close")
    vim.wait(50)
    H.ok(clears > 0, "the card is removed from the screen")
    H.eq(vim.uv.fs_stat(card), nil, "...and from the disk")
    H.eq(vim.api.nvim_get_current_win(), before, "the window from before is the current one")
    H.ok(calibrate.run(), "calibration can be started again")
    calibrate.cancel()
    H.eq(#vim.api.nvim_list_wins(), 1, "cancel closes the window")
  end)
  terminal.draw, terminal.clear, terminal.available = real_draw, real_clear, real_available
  require("images.config").setup(nil)
  if not passed then error(failure, 0) end
end
