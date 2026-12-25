---@module 'images.drawable'
---@brief Whether a file can be drawn at once, and waiting for one that has to be converted or shrunk first.
---@description
--- The terminal takes raster pictures, so an SVG is converted to PNG the first time (`images.convert`), and of a picture
--- over `display.max_file_mb` a smaller copy is made. Both are a process that may take seconds, and an SVG may need the
--- one after the other. Whoever shows a picture asks here before drawing: `ready` for the usual case, `wait` for a file
--- there is no such PNG of yet. The process then runs in the background.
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

---@alias Images.Drawable.Step fun(on_done: fun(err: string|nil)): Images.Convert.Handle

--- What has to be made next before `file` can be drawn: nil when nothing has, and also when the draw will be refused
--- -- that is said at once. Starts no process itself.
---@param file string absolute path
---@return Images.Drawable.Step|nil
local function next_step(file)
  local convert, terminal = require("images.convert"), require("images.terminal")
  --- Whether ImageMagick can and may be given the file.
  local function makeable(path)
    return terminal.available() and require("images.proc").has_magick() and require("images.source").input(path) ~= nil
  end

  local raster = file
  if convert.is_svg(file) then
    local png = convert.converted(file)
    if not png then
      if not makeable(file) then return nil end
      return function(on_done)
        return convert.to_png_async(file, function(_, err)
          on_done(err)
        end)
      end
    end
    raster = png
  end

  local large = terminal.oversized(raster)
  if not (large and large.px) or convert.shrunk(raster, large.px) or not makeable(raster) then return nil end
  return function(on_done)
    return convert.shrink_async(raster, large.px, function(png, err)
      on_done(not png and large.refusal(err) or nil)
    end)
  end
end

--- Whether drawing `file` starts no process. True as well when the draw will be refused: that is said at once.
---@param file string absolute path
---@return boolean
function M.ready(file)
  return next_step(file) == nil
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
  end, { group = autocmd.group(GROUP, true), desc = "images.drawable: no longer wait for a window that is gone" })
end

---@param wait Images.Drawable.Wait
---@return boolean ended false when it had ended before
local function finish(wait)
  if not waiting[wait] then return false end
  waiting[wait] = nil
  if not next(waiting) then pcall(vim.api.nvim_del_augroup_by_name, GROUP) end
  return true
end

--- One step for an SVG, one for its size, and both again for a file saved in between.
local MAX_STEPS = 4

--- Make what `file` needs in the background and call `request.go` then.
---@param file string absolute path, one that is not `ready`
---@param request Images.Drawable.Request
---@return Images.Drawable.Wait
function M.wait(file, request)
  local job ---@type Images.Convert.Handle|nil
  local steps = 0
  ---@type Images.Drawable.Wait
  local wait = {}
  function wait.cancel()
    if not finish(wait) then return end
    if job then job.cancel() end
    if request.gone then vim.schedule(request.gone) end
  end
  if not next(waiting) then watch() end
  waiting[wait] = request.still
  ---@param err string|nil
  local function go_on(err)
    if not waiting[wait] then return end
    if not request.still() then return wait.cancel() end
    local step = not err and next_step(file) or nil
    if step and steps < MAX_STEPS then
      steps = steps + 1
      job = step(go_on)
      return
    end
    finish(wait)
    request.go(err or step and "the file changes while it is converted" or nil)
  end
  local first = next_step(file)
  if first then
    steps = 1
    job = first(go_on)
  else
    vim.schedule(go_on)
  end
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
