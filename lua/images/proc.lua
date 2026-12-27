---@module 'images.proc'
---@brief One place for how images.nvim starts external programs: a timeout, and ImageMagick's resource limits.
---@description
--- Two problems share one fix:
---
--- * A `vim.system(...):wait()` without a timeout freezes Neovim for as long as the process hangs (antivirus
---   holding the file, a network share, a broken image). Every call that has to answer synchronously goes through
---   `M.sync`, which passes `timeout = process.timeout_ms` (one value, one config key).
--- * No `magick` call used to set `-limit memory`/`-limit time`, so ImageMagick was loosed on arbitrary user
---   files with only the system's `policy.xml` as protection. `M.magick` puts the limits right after the binary
---   name in every argv; the values are `process.magick_memory` and `process.magick_time_s`.
---
--- Neither is a prerequisite: `process = { magick_memory = false }` leaves that limit off.

local start_argv = require("images.start_argv")

local M = {}

---@return ImagesNvim.ProcessConfig
local function cfg()
  local ok, conf = pcall(function()
    return require("images.config").get().process
  end)
  if ok and type(conf) == "table" then return conf end
  return { timeout_ms = 60000, magick_memory = "512MiB", magick_time_s = 60 }
end

--- The timeout for one external call, in ms.
---@return integer
function M.timeout_ms()
  local v = cfg().timeout_ms
  if type(v) ~= "number" or v <= 0 then return 60000 end
  return v
end

--- The tools `magick` runs as its first argument. Their name has to stay right after the binary: put after an
--- option, magick reads it as an input file ("no decode delegate for this image format `identify'").
local SUBCOMMANDS = {
  animate = true,
  compare = true,
  composite = true,
  conjure = true,
  convert = true,
  display = true,
  identify = true,
  import = true,
  mogrify = true,
  montage = true,
  stream = true,
}

--- How ImageMagick is started here: `magick` (version 7), or `convert` and `identify` (version 6, all that
--- Debian 12, Ubuntu 24.04 and older have). Not on Windows, where `convert.exe` is a system program that converts
--- file systems.
---@return "magick"|"convert"|nil
function M.magick_bin()
  local executable = require("lib.nvim.cross.executable")
  if executable.exists("magick") then return "magick" end
  if vim.fn.has("win32") == 0 and executable.exists("convert") and executable.exists("identify") then return "convert" end
  return nil
end

--- Whether ImageMagick is installed, whichever version.
---@return boolean
function M.has_magick()
  return M.magick_bin() ~= nil
end

--- `argv` (`{ "magick", ... }`) with the resource limits inserted after the binary, or after its subcommand
--- (`magick identify`). Anything else is returned unchanged, so a caller can wrap an argv without checking what
--- it starts. With ImageMagick 6 the binary is its `convert`, or the subcommand itself (`identify`).
---@param argv string[]
---@return string[]
function M.magick(argv)
  if argv[1] ~= "magick" then return argv end
  local conf = cfg()
  local out = { "magick" }
  local first = 2
  if SUBCOMMANDS[argv[2]] then
    out[2] = argv[2]
    first = 3
  end
  if type(conf.magick_memory) == "string" and conf.magick_memory ~= "" then
    vim.list_extend(out, { "-limit", "memory", conf.magick_memory, "-limit", "map", conf.magick_memory })
  end
  if type(conf.magick_time_s) == "number" and conf.magick_time_s > 0 then
    vim.list_extend(out, { "-limit", "time", tostring(conf.magick_time_s) })
  end
  for i = first, #argv do
    out[#out + 1] = argv[i]
  end
  if M.magick_bin() == "convert" then
    if first == 3 then
      table.remove(out, 1)
    else
      out[1] = "convert"
    end
  end
  return out
end

--- `vim.system` options with the shared timeout added.
---@param opts table|nil
---@return table
function M.opts(opts)
  return vim.tbl_extend("keep", opts or {}, { timeout = M.timeout_ms() })
end

--- A process a signal ended (killed for lack of memory, by the user) reports exit code 0 beside its
--- signal. Nobody may take that for success, so the code becomes the shell's: 128 + signal.
---@param res vim.SystemCompleted
---@return vim.SystemCompleted
function M.settle(res)
  if res.code == 0 and (res.signal or 0) ~= 0 then res.code = 128 + res.signal end
  return res
end

--- Run `argv` to completion on the calling thread, but never longer than the timeout. A process that has to be
--- killed answers `timed_out = true` (and the exit code 124 `vim.system` reports).
---@param argv string[]
---@param opts table|nil  `vim.system` options
---@return vim.SystemCompleted result
---@return boolean timed_out
function M.sync(argv, opts)
  local ok, obj = pcall(vim.system, start_argv(M.magick(argv)), M.opts(opts))
  if not ok then return { code = -1, signal = 0, stdout = "", stderr = tostring(obj) }, false end
  local res = M.settle(obj:wait())
  return res, res.code == 124
end

--- Async `vim.system` for an argv, with the limits and the timeout. `on_exit` is called exactly once, also
--- for a program that could not be started (code -1, the reason in `stderr`; the return value is nil then).
---@param argv string[]
---@param opts table|nil
---@param on_exit fun(result: vim.SystemCompleted)
---@return vim.SystemObj|nil
function M.async(argv, opts, on_exit)
  local ok, obj = pcall(vim.system, start_argv(M.magick(argv)), M.opts(opts), function(res)
    on_exit(M.settle(res))
  end)
  if ok then return obj end
  -- No process, no exit: whoever waits for `on_exit` would wait for good.
  vim.schedule(function()
    on_exit({ code = -1, signal = 0, stdout = "", stderr = tostring(obj) })
  end)
  return nil
end

--- What is said when ImageMagick takes a picture an SVG carries inside for the name of a file.
M.NO_EMBEDDED = "this ImageMagick cannot read the pictures an SVG carries inside; version 7.1.2-26 or newer can, "
  .. "and so can this one with rsvg-convert (package librsvg2-bin)"

--- Why ImageMagick failed, for a message: what it wrote, without the contents of an embedded picture.
---
--- From 7.1.2-14 to 7.1.2-25 its own SVG reader opens `data:image/png;base64,...` like a file, does not find one, and
--- gives up the whole drawing: "unable to open image 'image/png;base64,iVBO...': No such file or directory". Told by
--- that text and not by the version: with librsvg the same versions read such an SVG. The quotes differ between
--- versions (`...', '...').
---@param stderr string|nil
---@return string
function M.reason(stderr)
  local text = vim.trim(stderr or "")
  if text:find("unable to open image%s+[^%w%s]*image/[%w.+-]+;base64,") then return M.NO_EMBEDDED end
  return (text:gsub(";base64,[^'`\"]*", ";base64,..."))
end

return M
