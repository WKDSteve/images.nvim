---@module 'images.drawable'
---@brief Whether a file can be drawn at once, and waiting for one that has to be converted first.
---@description
--- The terminal takes raster pictures, so an SVG is converted to PNG the first time (`images.convert`), and that is a
--- process that may take seconds. Whoever shows a picture asks here before drawing: `ready` for the usual case, `wait`
--- for an SVG that is not converted yet. The conversion then runs in the background.
---
--- A picture somebody waits for counts as one that is on screen: `images.terminal.clear` takes both away. A wait also
--- ends when the place it was for is gone (`still`). The process stops with the last one that waits for it.

local M = {}

---@class Images.Drawable.Wait
---@field cancel fun() no longer wait; `gone` runs, `go` does not

---@class Images.Drawable.Request
---@field go fun(err: string|nil) the file can be drawn now, or why it never will; runs later, on the main loop
---@field still fun(): boolean whether the place the picture is for is still there
---@field gone fun()|nil instead of `go`, a tick after the wait has ended without an answer

---@type table<Images.Drawable.Wait, fun(): boolean>
local waiting = {}
local GROUP = "images.drawable"

--- Whether drawing `file` starts no conversion. True as well when the draw will be refused: that is said at once.
---@param file string absolute path
---@return boolean
function M.ready(file)
  local convert = require("images.convert")
  if not convert.is_svg(file) then return true end
  if not (require("images.terminal").available() and require("images.proc").has_magick()) then return true end
  if convert.converted(file) then return true end
  return require("images.source").input(file) == nil
end

--- Watch for windows that close or show another buffer, as long as anybody waits.
---@return nil
local function watch()
  local autocmd = require("lib.nvim.bindings.autocmd")
  autocmd.create({ "WinClosed", "BufWinEnter", "BufWinLeave" }, function()
    -- the window still has its old state within the event
    vim.schedule(function()
      for _, wait in ipairs(vim.tbl_keys(waiting)) do
        local still = waiting[wait]
        if still and not still() then wait.cancel() end
      end
    end)
  end, { group = autocmd.group(GROUP, true), desc = "images.drawable: stop converting for a window that is gone" })
end

---@param wait Images.Drawable.Wait
---@return boolean ended false when it had ended before
local function finish(wait)
  if not waiting[wait] then return false end
  waiting[wait] = nil
  if not next(waiting) then pcall(vim.api.nvim_del_augroup_by_name, GROUP) end
  return true
end

--- Convert `file` in the background and call `request.go` then.
---@param file string absolute path, one that is not `ready`
---@param request Images.Drawable.Request
---@return Images.Drawable.Wait
function M.wait(file, request)
  local job ---@type Images.Convert.Handle
  ---@type Images.Drawable.Wait
  local wait = {}
  function wait.cancel()
    if not finish(wait) then return end
    job.cancel()
    if request.gone then vim.schedule(request.gone) end
  end
  if not next(waiting) then watch() end
  waiting[wait] = request.still
  job = require("images.convert").to_png_async(file, function(_, err)
    if not request.still() then return wait.cancel() end
    if finish(wait) then request.go(err) end
  end)
  return wait
end

--- End every wait: the pictures on screen are taken away.
---@return nil
function M.drop()
  for _, wait in ipairs(vim.tbl_keys(waiting)) do
    wait.cancel()
  end
end

return M
