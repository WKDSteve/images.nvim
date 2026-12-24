-- The startup file of the sheets images-show-on-open-*.sheet.lua: images.nvim is set up while the editor starts, before
-- it reads the files of its command line, as a plugin manager does it with `lazy = false`. The bytes of the pictures are
-- counted instead of sent (`_G.count_pictures`), and `_G.events` lists in order what the terminal would see: "clear",
-- and `{ file, row, col, cols, rows }` for a picture.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
dofile(vim.fn.getcwd() .. "/TESTS/minimal_init.lua")
dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")

_G.count_pictures()
_G.events = {}
local terminal = require("images.terminal")
local draw, clear = terminal.draw, terminal.clear
---@diagnostic disable-next-line: duplicate-set-field
terminal.draw = function(...)
  local ok, err = draw(...)
  if ok then _G.events[#_G.events + 1] = _G.draws[#_G.draws] end
  return ok, err
end
---@diagnostic disable-next-line: duplicate-set-field
terminal.clear = function()
  -- a clear with no picture on the screen does nothing
  if terminal.is_showing() then _G.events[#_G.events + 1] = "clear" end
  return clear()
end

require("images").setup({
  deps_popup = false,
  display = { terminal_probe = false, assume_supported = true, show_on_open = true },
})

---What the terminal shows by now: the names of the pictures drawn since the last clear.
---@return string
function _G.shown()
  local names = {}
  for _, event in ipairs(_G.events) do
    if event == "clear" then
      names = {}
    else
      names[#names + 1] = vim.fs.basename(event.file)
    end
  end
  return table.concat(names, " ")
end

---Whether the last picture lies inside window `win`, cell for cell (and so on no other window).
---@param win integer
---@return boolean
function _G.inside(win)
  local d = _G.draws[#_G.draws]
  local pos = vim.api.nvim_win_get_position(win)
  local bottom, right = pos[1] + vim.api.nvim_win_get_height(win), pos[2] + vim.api.nvim_win_get_width(win)
  if d.row > pos[1] and d.col > pos[2] and d.row + d.rows - 1 <= bottom and d.col + d.cols - 1 <= right then return true end
  error(("%s is not in the window %d,%d to %d,%d"):format(vim.inspect(d), pos[1] + 1, pos[2] + 1, bottom, right), 0)
end
