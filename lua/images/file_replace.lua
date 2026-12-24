---@module 'images.file_replace'
---@brief Put a finished temporary file in the place of another file.
---@description
--- A rename is the safe way: the target is the old file or the new one, never half of either. But a
--- rename replaces the *name*, not the file, and that is wrong for some targets:
---  - a symbolic link would become a plain file, the file it points to would stay as it was
---  - a file with several names (hard links) would be replaced under one of them only
---  - a write-protected file would be replaced although it is protected
---  - Windows refuses the rename while a program has the target open
--- For the first the file the link points to is replaced, the second and the last are written into, the
--- third is refused.

local M = {}

local uv = vim.uv

---@param path string
---@return string|nil bytes
---@return string|nil err
local function read(path)
  local fd, err = io.open(path, "rb")
  if not fd then return nil, err end
  local bytes, read_err = fd:read("*a")
  fd:close()
  return bytes, read_err
end

---Make `bytes` the content of an open file. The end is cut last, so what the file occupied stays its own.
---@param fd integer
---@param bytes string
---@return boolean ok
---@return string|nil err
local function fill(fd, bytes)
  local at = 0
  while at < #bytes do
    local n, err = uv.fs_write(fd, bytes:sub(at + 1), at)
    if not n or n == 0 then return false, err or "nothing written" end
    at = at + n
  end
  local ok, err = uv.fs_ftruncate(fd, #bytes)
  return ok and true or false, err
end

---Write the content of `src` into the file `dst`. When that fails (a full disk) `dst` gets its old content
---back. Not `fs_copyfile`: it deletes the target when it fails.
---@param src string
---@param dst string
---@return boolean ok
---@return string|nil err
local function write_into(src, dst)
  local new, new_err = read(src)
  if not new then return false, new_err end
  local exists = uv.fs_stat(dst) ~= nil
  local old, old_err = read(dst)
  if exists and not old then return false, old_err end
  local fd, open_err = uv.fs_open(dst, exists and "r+" or "w", 420) -- 0644
  if not fd then return false, open_err end
  local ok, err = fill(fd, new)
  if not ok and old then fill(fd, old) end
  local closed, close_err = uv.fs_close(fd)
  if not (ok and closed) then return false, err or close_err end
  pcall(uv.fs_unlink, src)
  return true
end

---Move `src` to `dst`, replacing what is there. On failure `src` still exists.
---
---`fs_rename` fails across drive boundaries (EXDEV, the everyday case between a temporary directory
---on C: and a repository on D:). Falls back to copying `src` into a *staging* file next to `dst`
---(same directory, hence always the same volume) and renaming that into place, rather than copying
---straight over `dst`: an interrupted copy would leave `dst` cut short.
---@param src string
---@param dst string
---@return boolean ok
---@return string|nil err
function M.move(src, dst)
  -- a link: the file behind it, so that this one is replaced as safely as any other
  dst = uv.fs_realpath(dst) or dst
  local there = uv.fs_lstat(dst)
  if there then
    if uv.fs_stat(dst) and not uv.fs_access(dst, "W") then return false, "the file is write-protected: " .. dst end
    if there.type == "link" or (there.nlink or 1) > 1 then return write_into(src, dst) end
  end

  local renamed, rename_err = uv.fs_rename(src, dst)
  if renamed then return true end

  local dir = vim.fn.fnamemodify(dst, ":h")
  local staging = ("%s/.%s.%d.tmp"):format(dir, vim.fn.fnamemodify(dst, ":t"), uv.hrtime())
  if uv.fs_copyfile(src, staging) then
    if uv.fs_rename(staging, dst) then
      pcall(uv.fs_unlink, src)
      return true
    end
    pcall(uv.fs_unlink, staging)
    -- The new file is complete and lies in the same folder, only the name is held: a program has it open.
    if there then return write_into(src, dst) end
  end
  return false, rename_err
end

return M
