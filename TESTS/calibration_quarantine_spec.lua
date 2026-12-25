-- TESTS/calibration_quarantine_spec.lua -- a broken calibration file is copied aside before it is
-- rewritten, every broken version to a file of its own.

local function write(path, bytes)
  local fh = assert(io.open(path, "wb"))
  fh:write(bytes)
  fh:close()
end

local function read(path)
  local fh = io.open(path, "rb")
  if not fh then return nil end
  local bytes = fh:read("*a")
  fh:close()
  return bytes
end

---Run `fn` as if lib.nvim were too old to have `fs.quarantine`.
local function without_quarantine(fn)
  local name = "lib.nvim.fs.quarantine"
  local loaded, preload = package.loaded[name], package.preload[name]
  package.loaded[name] = nil
  -- lib.nvim.fs.may_replace holds its own reference to it, so that one has to be loaded anew
  local dependent = "lib.nvim.fs.may_replace"
  local kept = package.loaded[dependent]
  package.loaded[dependent] = nil
  package.preload[name] = function()
    error("not there")
  end
  local ok, err = pcall(fn)
  package.loaded[name], package.preload[name] = loaded, preload
  package.loaded[dependent] = kept
  assert(ok, err)
end

---Run `fn` with `require("lib.nvim.fs.may_replace")` answering `module`, or failing when it is nil (an older
---lib.nvim).
local function with_lib_may_replace(module, fn)
  local name = "lib.nvim.fs.may_replace"
  local loaded, preload = package.loaded[name], package.preload[name]
  package.loaded[name] = nil
  package.preload[name] = function()
    if module then return module end
    error("not there")
  end
  local ok, err = pcall(fn)
  package.loaded[name], package.preload[name] = loaded, preload
  assert(ok, err)
end

---@param H table harness from TESTS/harness.lua
return function(H)
  local calibration = require("images.calibration")
  local real_path = calibration.path
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/calibration.json"
  calibration.path = function()
    return path
  end

  write(path, "{ broken one")
  H.ok(calibration.save({ cell_aspect = 0.4 }), "the first broken file is replaced")
  write(path, "{ broken two")
  local _, load_err = calibration.load(true)
  H.contains(load_err or "", "calibration.json.corrupt.2", "the message names the real backup")
  H.ok(calibration.save({ cell_aspect = 0.5 }), "the second broken file is replaced")
  H.eq(read(path .. ".corrupt"), "{ broken one", "the first version is still there")
  H.eq(read(path .. ".corrupt.2"), "{ broken two", "and the second one")

  without_quarantine(function()
    write(path, "{ broken three")
    calibration.load(true)
    local saved = calibration.save({ cell_aspect = 0.6 })
    H.falsy(saved, "without a copy nothing is saved")
    H.eq(read(path), "{ broken three", "and the file stays as it is")
  end)

  -- a file that cannot be read right now is not an empty one
  write(path, '{"cell_aspect":0.7}')
  local real_open = io.open
  io.open = function(name, mode)
    if name == path and mode == "r" then return nil, "Permission denied" end
    return real_open(name, mode)
  end
  local saved, save_err = calibration.save({ terminal_padding = { row = 1, col = 1 } })
  io.open = real_open
  H.falsy(saved, "an unreadable file is not replaced")
  H.contains(save_err or "", "cannot be read", "and the reason says so")
  H.eq(read(path), '{"cell_aspect":0.7}', "the file stays as it is")

  -- a BOM does not make valid data damaged
  vim.fn.delete(path .. ".corrupt")
  vim.fn.delete(path .. ".corrupt.2")
  write(path, '\239\187\191{"cell_aspect":0.8}')
  H.eq(calibration.load(true).cell_aspect, 0.8, "a file with a BOM is read")
  H.ok(calibration.save({ terminal_padding = { row = 1, col = 1 } }), "and saved over")
  H.eq(calibration.load(true).cell_aspect, 0.8, "with its values kept")
  H.eq(read(path .. ".corrupt"), nil, "and no copy of valid data")

  -- lib.nvim.fs.may_replace decides whether the file may be written
  local held = '{"cell_aspect":0.9}'
  write(path, held)
  with_lib_may_replace(function()
    return false, nil, "lib says no"
  end, function()
    local ok, why = calibration.save({ cell_aspect = 1.0 })
    H.falsy(ok, "lib.nvim.fs.may_replace is asked and obeyed")
    H.contains(why or "", "lib says no", "with its reason")
    H.eq(read(path), held, "the file stays as it is")
  end)

  -- an older lib.nvim copies nothing: a broken file stays, a healthy one is saved
  with_lib_may_replace(nil, function()
    write(path, "{ broken four")
    calibration.load(true)
    H.falsy(calibration.save({ cell_aspect = 1.1 }), "a broken file is not replaced without the lib check")
    H.eq(read(path), "{ broken four", "and stays as it is")
    H.eq(read(path .. ".corrupt"), nil, "with no copy made")
    write(path, held)
    calibration.load(true)
    H.ok(calibration.save({ cell_aspect = 1.2 }), "a healthy file is still saved")
    -- a refusal for another reason names that reason, not the older lib.nvim
    calibration.load(true)
    local real_stat = vim.uv.fs_stat
    vim.uv.fs_stat = function(p, ...)
      local stat, err, code = real_stat(p, ...)
      if stat and p == path then stat.size = stat.size + 1 end
      return stat, err, code
    end
    local ran, ok, why = pcall(calibration.save, { cell_aspect = 1.3 })
    vim.uv.fs_stat = real_stat
    H.ok(ran and not ok, "a short read is refused")
    H.contains(why or "", "short read", "and says so")
  end)

  calibration.path = real_path
  calibration.load(true)
  vim.fn.delete(dir, "rf")
end
