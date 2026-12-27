---@module 'images.tmux_origin'
---@brief Where this Neovim's pane starts on the outer terminal, under tmux.
---@description
--- tmux hands a passthrough sequence to the outer terminal at the cursor of that
--- TERMINAL, wherever tmux left it, not at the cursor of the pane (measured with
--- tmux 3.4). An image therefore has to bring its position along, in the
--- terminal's own cells: the cell in the pane plus the offset this module knows.
---
--- The offset is asked from tmux once (about 5 ms) and kept until Neovim is
--- resized (splitting a window, closing a pane and zooming do that) or gets the
--- focus back (tmux tells it with `focus-events on`). A draw that finds it older
--- than `MAX_AGE_MS` uses it and has it refreshed without waiting.
---
--- So the kept offset is wrong for one draw after a change that moves the pane
--- and leaves its size alone, when no focus event came with it: panes of equal
--- size swapped, the status line moved from bottom to top, a client that scrolls
--- over a larger window. The draw after the refresh is right again. And one
--- offset is all there is: with two clients of different size attached to one
--- session, tmux answers for one.

local M = {}

--- A kept offset older than this is refreshed in the background by the next draw.
M.MAX_AGE_MS = 5000
--- How long the first question may hold up a draw.
M.TIMEOUT_MS = 500

M.FORMAT = "#{pane_top},#{pane_left},#{status-position},#{status},#{window_offset_y},#{window_offset_x}"

---@class Images.TmuxOrigin
---@field row integer rows of the terminal above the pane
---@field col integer columns of the terminal left of the pane

---@type { origin: Images.TmuxOrigin, at: integer }|nil
local kept = nil
local asking = false
local watching = false
--- Raised by every `M.reset`: an answer to a question from before it is dropped.
local generation = 0

--- The command that asks for this pane.
---@param env table environment to read
---@return string[]
function M.argv(env)
  local argv = { "tmux", "display-message", "-p" }
  if type(env.TMUX_PANE) == "string" and env.TMUX_PANE ~= "" then vim.list_extend(argv, { "-t", env.TMUX_PANE }) end
  argv[#argv + 1] = M.FORMAT
  return argv
end

--- Read tmux's answer to `M.FORMAT`.
---@param text string|nil
---@return Images.TmuxOrigin|nil
function M.parse(text)
  local top, left, position, status, off_y, off_x = vim.trim(text or ""):match("^(%d+),(%d+),(%a*),(%w*),(%d*),(%d*)$")
  if not top then return nil end
  -- `status` is off, on (one line) or the number of lines; the pane's top does not count them
  local above = 0
  if position == "top" and status ~= "off" then above = tonumber(status) or 1 end
  -- a window larger than its client: the part that shows starts at this offset (empty otherwise)
  return {
    row = above + tonumber(top) - (tonumber(off_y) or 0),
    col = tonumber(left) - (tonumber(off_x) or 0),
  }
end

---@param res vim.SystemCompleted|nil
---@return Images.TmuxOrigin
local function keep(res)
  local origin = res and res.code == 0 and M.parse(res.stdout) or nil
  -- No answer: a single pane with its status line below is the best guess, and is not asked for at every draw.
  origin = origin or (kept and kept.origin) or { row = 0, col = 0 }
  kept = { origin = origin, at = vim.uv.now() }
  return origin
end

--- The offset of the pane. Waits for tmux only when none is known since the last change.
---@return Images.TmuxOrigin
function M.get()
  if not watching then
    -- only an editor that draws under tmux needs these
    watching = true
    local autocmd = require("lib.nvim.bindings.autocmd")
    autocmd.create({ "VimResized", "FocusGained" }, M.reset, {
      group = autocmd.group("images.tmux_origin", true),
      desc = "images: ask tmux again where the pane is",
    })
  end
  if not kept then
    local ok, res = pcall(function()
      return vim.system(require("images.start_argv")(M.argv(vim.env)), { text = true }):wait(M.TIMEOUT_MS)
    end)
    return keep(ok and res or nil)
  end
  if not asking and vim.uv.now() - kept.at > M.MAX_AGE_MS then
    local mine = generation
    asking = pcall(vim.system, require("images.start_argv")(M.argv(vim.env)), { text = true }, function(res)
      vim.schedule(function()
        asking = false
        if mine == generation then keep(res) end
      end)
    end)
  end
  return kept.origin
end

--- Forget the offset; the next draw asks again.
---@return nil
function M.reset()
  kept = nil
  generation = generation + 1
end

return M
