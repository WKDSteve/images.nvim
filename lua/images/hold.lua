---@module 'images.hold'
--- Remember a place in a buffer while a prompt is open or a program runs, and
--- say where it is by then.
---
--- A local stand-in for `lib.nvim.buffer.hold`, same call and same behaviour;
--- it goes once the lib.nvim release that has it is required.

local api = vim.api
local ns = api.nvim_create_namespace("images.hold")

local M = {}

---Row, column, end row, end column: 0-based, in bytes, end-exclusive.
---@alias ImagesNvim.Span { [1]: integer, [2]: integer, [3]: integer, [4]: integer }

---Hold the place `from`, or the range up to `to`, in `buf`. The function that is
---returned gives it back: where the place is now, or nil when it is gone (the
---buffer was closed or reloaded, the line of the place deleted or replaced, the
---text of the range changed). Text typed before it only moves it, and undo does
---not bring a lost place back. Call it once, also when nothing is done.
---@param buf integer
---@param from { [1]: integer, [2]: integer }
---@param to? { [1]: integer, [2]: integer }
---@return fun(): ImagesNvim.Span|nil release
function M.hold(buf, from, to)
  local text = to and api.nvim_buf_get_text(buf, from[1], from[2], to[1], to[2], {})
  local tick = api.nvim_buf_get_changedtick(buf)
  local opts = { invalidate = true, undo_restore = false }
  if to then
    opts.end_row, opts.end_col = to[1], to[2]
  else
    -- the whole line, its end included: also an empty one is gone once deleted
    opts.end_row, opts.end_col, opts.strict = from[1] + 1, 0, false
  end
  local marked, area = pcall(api.nvim_buf_set_extmark, buf, ns, from[1], to and from[2] or 0, opts)
  local point = marked and not to and api.nvim_buf_set_extmark(buf, ns, from[1], from[2], {})
  return function()
    if not api.nvim_buf_is_loaded(buf) then return nil end
    if not marked then
      -- Neovim 0.9 has no `invalidate`: only an untouched buffer is certain
      local last = to or from
      return api.nvim_buf_get_changedtick(buf) == tick and { from[1], from[2], last[1], last[2] } or nil
    end
    local at = api.nvim_buf_get_extmark_by_id(buf, ns, area, { details = true })
    api.nvim_buf_del_extmark(buf, ns, area)
    if point then
      local now = api.nvim_buf_get_extmark_by_id(buf, ns, point, {})
      api.nvim_buf_del_extmark(buf, ns, point)
      return at[1] and now[1] and { now[1], now[2], now[1], now[2] } or nil
    end
    if not at[1] then return nil end
    local span = { at[1], at[2], at[3].end_row, at[3].end_col }
    local now = api.nvim_buf_get_text(buf, span[1], span[2], span[3], span[4], {})
    return vim.deep_equal(now, text) and span or nil
  end
end

return M
