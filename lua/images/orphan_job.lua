---@module 'images.orphan_job'
---@brief The one search for unused images somebody waits for: says that it runs, and can be stopped.
---@description
--- `:Image orphans` and the delete action of the tree read every document of the project, in slices, while the
--- editor goes on. There is one such search at a time. One that takes a moment says so, and how to stop it.

local M = {}

---After how many milliseconds a search that still runs is worth a message.
M.NOTE_MS = 300

---@class Images.OrphanJob
---@field what string
---@field cancel? fun()
---@field done fun(...)

---@type Images.OrphanJob|nil
local running = nil

---@param message string
local function say(message)
  vim.notify("images.nvim: " .. message, vim.log.levels.INFO)
end

---@return string
local function how_to_stop()
  return ("`:%s orphans cancel` stops it"):format(require("images.config").get().command or "Image")
end

---What is being searched for right now.
---@return string|nil
function M.running()
  return running and running.what
end

---Start a search. While another one runs nothing starts, and that is said.
---@param what string  "looking for unused images"
---@param begin fun(finish: fun(...)): fun()  starts it and returns what cancels it; hands `finish` the result
---@param done fun(...)  called once with what `finish` got, or with nothing when the search was stopped
---@return boolean started
function M.start(what, begin, done)
  if running then
    say(("still %s, %s"):format(running.what, how_to_stop()))
    return false
  end
  ---@type Images.OrphanJob
  local job = { what = what, done = done }
  running = job
  local ok, cancel = pcall(begin, function(...)
    if running ~= job then return end
    running = nil
    done(...)
  end)
  if not ok then
    if running == job then running = nil end
    error(cancel, 0)
  end
  job.cancel = cancel
  vim.defer_fn(function()
    if running == job then say(("%s … (%s)"):format(what, how_to_stop())) end
  end, M.NOTE_MS)
  return true
end

---Stop the search that runs. What it found so far is not used for anything.
---@return boolean stopped
function M.cancel()
  local job = running
  if not job then
    say("no search for unused images is running")
    return false
  end
  running = nil
  if job.cancel then job.cancel() end
  say("search stopped")
  job.done()
  return true
end

return M
