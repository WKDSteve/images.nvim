-- Feature images.calibrate (TESTS/sheets/features.lua): `:Image calibrate` moves a test card with keys and stores the
-- correction, after asking, in the data folder of the child. Whether the card sits right only a person can see.
return {
  id = "images.calibrate",
  feature = "images.calibrate",
  title = "images.nvim: the calibration is stored only after Save, is in use at once and after a restart",
  engine = "rpc",
  sizes = { { rows = 30, cols = 110 } },
  prompts = "real",
  requires = {
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  -- minimal_init puts the file below a new temp name in every editor: here it is where the plugin has it, in the data
  -- folder of the child, which stays the same after the restart
  local calibration = require("images.calibration")
  calibration.path = function() return vim.fs.joinpath(vim.fn.stdpath("data"), "images.nvim", "calibration.json") end
  calibration.load(true)
  _G.desk({ display = { assume_supported = true } })
  _G.count_pictures()
  function _G.title()
    local out = {}
    for _, chunk in ipairs(vim.api.nvim_win_get_config(0).title or {}) do out[#out + 1] = chunk[1] end
    return table.concat(out)
  end
  function _G.in_use(row, col)
    local padding = require("images.config").get().display.terminal_padding
    return _G.eq({ padding.row, padding.col }, { row, col })
  end
  function _G.stored() return require("images.calibration").load() end]],
      note = "images.nvim set up (the terminal taken as image-capable), the test card is not drawn but counted",
    },
    { lua = [[_G.aspect = require("images.scale").CELL_ASPECT]], note = "the aspect in use" },
    { keys = ":Image calibrate<CR>", note = ":Image calibrate" },
    { wait = [[_G.title():find("row 0   col 0", 1, true)]], timeout = 15000, note = "the calibration window, nothing moved" },
    { keys = "jllh", note = "one row down, two columns right, one back" },
    { expect = [[_G.title():find("row 1   col 1", 1, true) ~= nil]], note = "the title counts along" },
    { keys = "++", note = "the cells two steps wider" },
    { expect = [[_G.title():find(("aspect %.2f"):format(_G.aspect + 0.02), 1, true) ~= nil]], note = "the title says so, too" },
    { keys = "<CR>", note = "<CR>: accept" },
    { wait = [[_G.screen():find("Apply this calibration", 1, true)]], timeout = 15000, note = "it asks whether to save" },
    { input = "<CR>", note = "<CR>: the first answer" },
    { wait = [[_G.noted("Not saved")]], timeout = 15000, note = "it only shows the values" },
    {
      expect = [[_G.eq(_G.stored(), {}) and _G.in_use(0, 0)]],
      note = "nothing is stored, nothing in use has changed",
    },
    { keys = ":Image calibrate<CR>", note = ":Image calibrate again" },
    { wait = [[_G.title():find("row 0   col 0", 1, true)]], timeout = 15000, note = "it starts from what is in use" },
    { keys = "jl+", note = "one row, one column, one step" },
    { keys = "<CR>", note = "accept" },
    { wait = [[_G.screen():find("Apply this calibration", 1, true)]], timeout = 15000, note = "it asks" },
    { input = "<Right>", note = "the other button" },
    { input = "<CR>", note = "Save" },
    { wait = [[_G.noted("Saved (") or _G.loud() ~= ""]], timeout = 15000, note = "it has answered" },
    {
      expect = [[_G.eq(_G.stored().terminal_padding, { row = 1, col = 1 }) and _G.eq(("%.2f"):format(_G.stored().cell_aspect), ("%.2f"):format(_G.aspect + 0.01))]],
      note = "the values are stored",
    },
    {
      expect = [[_G.eq(("%.2f"):format(require("images.scale").CELL_ASPECT), ("%.2f"):format(_G.aspect + 0.01))]],
      note = "and in use at once",
    },
    { restart = true, note = "the editor quits and starts again" },
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
  -- minimal_init puts the file below a new temp name in every editor: here it is where the plugin has it, in the data
  -- folder of the child, which stays the same after the restart
  local calibration = require("images.calibration")
  calibration.path = function() return vim.fs.joinpath(vim.fn.stdpath("data"), "images.nvim", "calibration.json") end
  calibration.load(true)
  _G.desk({ display = { assume_supported = true } })
  _G.count_pictures()
  function _G.title()
    local out = {}
    for _, chunk in ipairs(vim.api.nvim_win_get_config(0).title or {}) do out[#out + 1] = chunk[1] end
    return table.concat(out)
  end
  function _G.in_use(row, col)
    local padding = require("images.config").get().display.terminal_padding
    return _G.eq({ padding.row, padding.col }, { row, col })
  end
  function _G.stored() return require("images.calibration").load() end]],
      note = "images.nvim set up again",
    },
    {
      expect = [[_G.in_use(1, 1)]],
      note = "the stored correction is in use",
    },
    { keys = ":Image calibrate<CR>", note = ":Image calibrate" },
    { wait = [[_G.title():find("row 1   col 1", 1, true)]], timeout = 15000, note = "it starts from the stored values" },
    { keys = "r", note = "r: back to nothing" },
    { expect = [[_G.title():find("row 0   col 0", 1, true) ~= nil]], note = "the title says so" },
    { keys = "q", note = "q: cancel" },
    { wait = [[_G.noted("Calibration cancelled")]], timeout = 15000, note = "cancelled" },
    { expect = [[_G.eq(_G.stored().terminal_padding, { row = 1, col = 1 })]], note = "what is stored is as it was" },
  },
  manual = {
    "Once per terminal: the card moves a cell with each of hjkl, + and - change its shape, and it can be brought to sit flush with the frame",
  },
}
