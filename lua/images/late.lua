---@module 'images.late'
---@brief Whether a window may still open for an answer that took a while.

local M = {}

--- Remember where the user asks from. The returned function says later whether a window may open for the answer
--- without taking them away from something else: in normal mode, in the same window with the same buffer. Waiting
--- for a motion or for the one command of `<C-o>` is not normal mode here: a window opening then would take the key
--- that is meant for the buffer. A dialog or menu that closed itself after the choice does not count as having gone
--- elsewhere.
---@return fun(): boolean
function M.watch()
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local floating = vim.api.nvim_win_get_config(win).relative ~= ""
  return function()
    local now = vim.api.nvim_get_mode()
    -- "no", "niI" and the like begin with "n" too; "nt" is the normal mode of a terminal buffer
    if now.blocking or (now.mode ~= "n" and now.mode ~= "nt") or vim.fn.getcmdwintype() ~= "" then return false end
    if not vim.api.nvim_win_is_valid(win) then return floating end
    return vim.api.nvim_get_current_win() == win and vim.api.nvim_get_current_buf() == buf
  end
end

return M
