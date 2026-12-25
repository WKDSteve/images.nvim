---@module 'images.calibration'
---@brief Persist measured placement values across restarts.
---@description
--- `:Image calibrate` produces values that hold for *this* terminal
--- installation — not for the plugin, and not for a project. They therefore
--- belong neither in the repository's configuration nor in a `setup()` spec
--- the user may well sync between machines: the same `terminal_padding` or
--- `cell_aspect` would simply be wrong on another machine with a different
--- font size.
---
--- So `stdpath("data")`, where machine-local state belongs, and deliberately
--- **not** an edit to the user's spec. A plugin that writes into someone
--- else's configuration files unasked is a plugin they stop trusting at the
--- next update — and a merge conflict in a versioned dotfile collection would
--- be poor thanks for a calibration.
---
--- **Precedence.** Defaults < stored calibration < explicit `setup()` options.
--- Whoever writes a value into their own spec is always right: they decided,
--- the calibration merely measured. `:Image calibrate` points it out when such
--- an option shadows the measured value — being silently overridden would be
--- the worst of the three outcomes.

local M = {}

---@internal
---@return string dir
local function dir()
  return vim.fs.joinpath(vim.fn.stdpath("data"), "images.nvim")
end

--- Path of the calibration file.
---@return string
function M.path()
  return vim.fs.joinpath(dir(), "calibration.json")
end

---@type table|nil
local cached = nil
---@type boolean
local loaded = false
---@type string|nil
local load_err = nil

--- The file exists but the last `load` could not read it: `save` must not replace what it never saw.
local unreadable = false

---@internal
--- An editor on Windows may put a BOM in front of the JSON.
---@param raw string
---@return string
local function without_bom(raw)
  return (raw:gsub("^\239\187\191", ""))
end

---@internal
---@param raw string
---@return boolean
local function is_values(raw)
  local ok, decoded = pcall(vim.json.decode, without_bom(raw))
  return ok and type(decoded) == "table"
end

---@internal
--- Whether `path` may be written again: `lib.nvim.fs.may_replace`, which first copies a file that does not decode
--- beside itself and says no whenever there is doubt. A lib.nvim without it copies nothing, so only a missing, empty
--- or decodable file may be written then; anything else stays as it is.
---@param path string
---@param decodes fun(raw: string): boolean  whether these bytes are a file of this kind
---@return boolean safe
---@return string|nil backup  # set when the file was broken: the file that now holds its bytes
---@return string|nil err  # set when it may not be written
local function may_replace(path, decodes)
  local found, may_replace_lib = pcall(require, "lib.nvim.fs.may_replace")
  if found then return may_replace_lib(path, decodes) end
  local uv = vim.uv or vim.loop
  local stat, stat_err, code = uv.fs_stat(path)
  if not stat then
    -- a link that leads nowhere answers ENOENT too
    local link, _, link_code = uv.fs_lstat(path)
    if code == "ENOENT" and not link and link_code == "ENOENT" then return true end
    return false, nil, tostring(stat_err)
  end
  if stat.type ~= "file" then return false, nil, "not a file: " .. path end
  local fh, open_err = io.open(path, "rb")
  if not fh then return false, nil, tostring(open_err) end
  local raw, read_err = fh:read("*a")
  fh:close()
  if not raw then return false, nil, tostring(read_err) end
  if #raw < stat.size then return false, nil, ("short read: %d of %d bytes of %s"):format(#raw, stat.size, path) end
  if raw == "" then return true end
  local ran, decoded = pcall(decodes, raw)
  if not ran then return false, nil, "decodes failed: " .. tostring(decoded) end
  if decoded == true then return true end
  return false, nil, "lib.nvim.fs.may_replace is missing, update lib.nvim"
end

--- Read the stored values. A missing or empty file is not an error case but
--- the normal state before the first calibration; a file that exists but
--- fails to decode as JSON is corrupt, which — unlike "missing" — is worth
--- surfacing (see `err`, and `:checkhealth images`).
---@param force boolean|nil discard the memoized result
---@return table values empty when nothing is stored, or the file is corrupt
---@return string|nil err set only when the file exists but could not be read
function M.load(force)
  if loaded and not force then return cached or {}, load_err end
  loaded = true
  cached = {}
  load_err = nil
  unreadable = false

  local raw, read_err
  local f, open_err = io.open(M.path(), "r")
  if f then
    raw, read_err = f:read("*a")
    f:close()
  else
    local stat, _, code = (vim.uv or vim.loop).fs_stat(M.path())
    if not stat and code == "ENOENT" then return cached, nil end
    read_err = open_err
  end
  if not raw then
    unreadable = true
    load_err = ("calibration file cannot be read: %s (%s)"):format(M.path(), tostring(read_err))
    return cached, load_err
  end
  if raw == "" then return cached, nil end

  local ok, decoded = pcall(vim.json.decode, without_bom(raw))
  if ok and type(decoded) == "table" then
    cached = decoded
  else
    -- `M.save` rewrites the whole file, so its bytes are kept beside it first. Without a
    -- copy, `save` leaves the file alone.
    local _, backup, kerr = may_replace(M.path(), is_values)
    load_err = ("calibration file is corrupt: %s (%s)"):format(
      M.path(),
      backup and ("original kept at " .. backup) or ("no copy of it: " .. tostring(kerr))
    )
  end
  return cached, load_err
end

--- Store values. Existing entries are kept, so a partial calibration does not
--- wipe an earlier complete one.
---@param values table
---@return boolean ok
---@return string|nil err
function M.save(values)
  if type(values) ~= "table" then return false, "no values given" end

  local stored, stored_err = M.load(true)
  if unreadable then return false, stored_err end
  local merged = vim.tbl_deep_extend("force", stored, values)

  local made = vim.fn.mkdir(dir(), "p")
  if made == 0 and vim.fn.isdirectory(dir()) == 0 then return false, "cannot create directory: " .. dir() end

  local ok_enc, encoded = pcall(vim.json.encode, merged)
  if not ok_enc then return false, "not serializable: " .. tostring(encoded) end

  local safe, _, kerr = may_replace(M.path(), is_values)
  if not safe then return false, ("not overwriting %s: %s"):format(M.path(), tostring(kerr)) end

  -- Into a temporary file first: a full disk is reported by `write`/`close` only,
  -- and the earlier measurement must survive it.
  local tmp = ("%s.%d.tmp"):format(M.path(), vim.uv.os_getpid())
  local f, ferr = io.open(tmp, "wb")
  if not f then return false, tostring(ferr) end
  local written, write_err = f:write(encoded)
  local closed, close_err = f:close()
  if not (written and closed) then
    pcall(vim.uv.fs_unlink, tmp)
    return false, tostring(write_err or close_err)
  end
  local moved, move_err = require("images.file_replace").move(tmp, M.path())
  if not moved then
    pcall(vim.uv.fs_unlink, tmp)
    return false, tostring(move_err)
  end

  cached, loaded = merged, true
  return true
end

--- Discard the stored values.
---@return boolean ok
function M.clear()
  cached, loaded = {}, true
  local ok = os.remove(M.path())
  return ok ~= nil or vim.fn.filereadable(M.path()) == 0
end

--- The two keys `:Image calibrate` ever writes (see `images.calibrate`'s
--- `offer_save`), with a check for the shape each must have. A persisted file
--- is untrusted input (SEC-33): it is user-editable JSON, not `setup()`
--- Lua, and `config.setup` deep-merges whatever `as_config` returns straight
--- into the live `display` table with no validation of its own.
---@type table<string, fun(v: any): boolean>
local KNOWN = {
  terminal_padding = function(v)
    return type(v) == "table" and type(v.row) == "number" and type(v.col) == "number"
  end,
  cell_aspect = function(v)
    return type(v) == "number"
  end,
}

--- The calibration as a `display` sub-table, shaped the way `config.setup`
--- expects it. Empty when nothing is stored, or when the stored file is
--- corrupt or hand-edited beyond the two keys above — everything then
--- behaves as if this module did not exist, rather than handing an
--- unvalidated table straight into the live configuration.
---@return table
function M.as_config()
  local values = M.load()
  local out = {}
  for key, is_valid in pairs(KNOWN) do
    local v = values[key]
    if v ~= nil and is_valid(v) then out[key] = v end
  end
  if vim.tbl_isempty(out) then return {} end
  return { display = out }
end

return M
