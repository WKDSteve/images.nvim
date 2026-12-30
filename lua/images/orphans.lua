---@module 'images.orphans'
---@brief Find image files in the target directory that no document of the project links.
---@description
--- The counterpart to `images.scan`, which reports unresolvable links — here it
--- is the other way round: files nobody references any more. Every document of
--- the project is asked (`images.orphan_index`), but only the images in the
--- configured `paste.dir` are judged: it is the one directory images.nvim
--- writes to itself, and an image anywhere else in the project may well be
--- unlinked for a good reason.

local M = {}

---@class Images.Orphan
---@field path string absolute path
---@field rel string path relative to the target directory
---@field stamp? string what tells whether it is still the same file, see `M.stamp`

--- Determine the target directory the same way pasting does (document
--- directory + `paste.dir`). Normalised, so that path comparisons in `M.find`
--- do not fail on mixed `/`/`\` (see `images.orphan_index.norm`).
---@param buf integer
---@return string|nil
local function target_dir(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return nil end
  local index = require("images.orphan_index")
  local doc_dir = index.norm(vim.fn.fnamemodify(name, ":p:h"))
  local sub = require("images.config").get().paste.dir or ""
  -- `./assets` and `assets/` name the folder `assets`: the paths built from it are compared as text
  return index.norm(index.collapse(index.norm((sub ~= "") and (doc_dir .. "/" .. sub) or doc_dir)))
end

--- What marks the top of a project.
local ROOT_MARKERS = { ".git", ".hg", ".svn", ".jj", ".obsidian" }

--- The folder whose documents are asked: the widest of the projects `doc_dir` lies in (a repository inside
--- another one may be linked from there). Outside of a project it is the working directory, when it holds
--- `doc_dir`, or `doc_dir` itself. Never the home folder or the top of a drive, that is no project.
---@param doc_dir string normalized
---@return string
function M.project_root(doc_dir)
  local index = require("images.orphan_index")
  local too_wide = require("images.integrations.tree").too_wide
  local cwd = index.file_key(index.norm(vim.fn.getcwd()))
  local project, below_cwd
  local dir = doc_dir
  while true do
    if not too_wide(dir) then
      for _, marker in ipairs(ROOT_MARKERS) do
        if vim.uv.fs_stat(dir .. "/" .. marker) then project = dir end
      end
      -- the working directory is where it really is, the way to `doc_dir` may lead over a link
      local real = index.file_key(dir) ~= cwd and vim.uv.fs_realpath(dir)
      if index.file_key(real and index.norm(real) or dir) == cwd then below_cwd = dir end
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir or parent == "." then return project or below_cwd or doc_dir end
    dir = parent
  end
end

---@class Images.OrphanRequest
---@field buf integer
---@field name string  the file of the buffer when the search began
---@field dir string   the target directory
---@field root string  the folder whose documents are asked
---@field opts Images.OrphanIndex.Opts

--- What to search for `buf`; nil when there is nothing to search, with the reason when there should be.
---@param buf integer
---@return Images.OrphanRequest|nil
---@return string|nil reason
---@return string|nil root
local function request(buf)
  if not vim.api.nvim_buf_is_loaded(buf) then return nil, "the document is closed" end
  local file = vim.api.nvim_buf_get_name(buf)
  if require("images.orphan_index").is_network(file) then
    -- Neovim 0.13 answers the top of a share with a slash at its end, 0.12 without
    local folder = vim.fs.dirname((file:gsub("\\", "/"))):gsub("/+$", "")
    return nil, require("images.orphan_index").NO_NETWORK .. folder, folder
  end
  local dir = target_dir(buf)
  if not dir or vim.fn.isdirectory(dir) == 0 then return nil end

  local index = require("images.orphan_index")
  local name = vim.api.nvim_buf_get_name(buf)
  local doc_dir = index.norm(vim.fn.fnamemodify(name, ":p:h"))
  local root = M.project_root(doc_dir)
  if require("images.integrations.tree").too_wide(root) then return nil, "no project, too much to search: " .. root, root end

  local extra = {
    text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"),
    dir = doc_dir,
    ext = vim.fn.fnamemodify(name, ":e"):lower(),
    buf = buf,
  }
  return { buf = buf, name = name, dir = dir, root = root, opts = { dirs = { dir }, fresh = true, texts = { extra } } }
end

--- The orphans in the answer to `req`.
---@param req Images.OrphanRequest
---@param result Images.OrphanIndex.Result
---@return Images.Orphan[]
---@return string|nil reason
---@return string root
local function answer_to(req, result)
  if result.partial then return {}, result.reason or "the project could not be read to the end", req.root end
  if not vim.api.nvim_buf_is_loaded(req.buf) or vim.api.nvim_buf_get_name(req.buf) ~= req.name then
    return {}, "the document was closed or renamed meanwhile", req.root
  end

  -- what the buffer displays counts too, wherever the resolver found it
  local index = require("images.orphan_index")
  local shown = {}
  for _, target in ipairs(require("images.scan").buffer(req.buf, nil, nil, { here = true })) do
    shown[index.file_key(index.collapse(index.norm(target.path)))] = true
  end

  local orphans = {}
  for path in pairs(result.orphans) do
    if not shown[index.file_key(path)] then
      orphans[#orphans + 1] = { path = path, rel = path:sub(#req.dir + 2), stamp = M.stamp(path) }
    end
  end
  table.sort(orphans, function(a, b)
    return a.rel < b.rel
  end)
  return orphans, nil, req.root
end

--- Find orphaned images: present in the target directory, but linked by no document of the project
--- (`M.project_root`) and not by the buffer, written or not. How a document is read, and why every doubt
--- keeps an image out of the list: `images.orphan_index`. `:Image orphans` offers to delete what is here, so
--- a project that could not be read to the end has no orphans, only a reason.
---
--- In one go, the editor waits; the commands use `M.search`.
---@param buf integer|nil default: current buffer
---@return Images.Orphan[]
---@return string|nil reason why the search could not tell; the list is empty then
---@return string|nil root the folder whose documents were asked
function M.find(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local req, reason, root = request(buf)
  if not req then return {}, reason, root end
  return answer_to(req, require("images.orphan_index").scan_sync(req.root, req.opts))
end

--- `M.find` in slices, while the editor goes on.
---@param buf integer
---@param cb fun(orphans: Images.Orphan[], reason: string|nil, root: string|nil) called later, once
---@param opts? { steady?: boolean }  `steady`: the answer decides about a delete, see `Images.OrphanIndex.Opts`
---@return fun() cancel  `cb` is not called after it
function M.search(buf, cb, opts)
  local req, reason, root = request(buf)
  if not req then
    local cancelled = false
    vim.schedule(function()
      if not cancelled then cb({}, reason, root) end
    end)
    return function()
      cancelled = true
    end
  end
  req.opts.steady = opts ~= nil and opts.steady == true
  return require("images.orphan_index").scan(req.root, function(result)
    cb(answer_to(req, result))
  end, req.opts)
end

--- What tells whether the file at `path` is still the one that was judged: its size and time.
---@param path string
---@return string|nil stamp  nil: there is no regular file
function M.stamp(path)
  local st = vim.uv.fs_lstat(path)
  if not st or st.type ~= "file" then return nil end
  return ("%d:%d:%d"):format(st.size, st.mtime.sec, st.mtime.nsec)
end

--- Why the file at `path` must be left alone: it is not the one that was judged.
---@param path string
---@param stamp string|nil
---@return string|nil why
local function other_file(path, stamp)
  local now = M.stamp(path)
  if not now then return "it is gone" end
  if now ~= stamp then return "it has changed since it was looked at" end
end

--- Where the mounted file systems are listed (WSL).
M.MOUNTS = "/proc/mounts"

--- Whether `path` lies on a drive of Windows, seen from WSL.
---@param path string
---@return boolean
local function on_windows_drive(path)
  local best, windows = "", false
  local list = io.open(M.MOUNTS, "r")
  if not list then return vim.startswith(path, "/mnt/") end
  for line in list:lines() do
    local at, kind = line:match("^%S+ (%S+) (%S+)")
    at = at and at:gsub("\\(%d%d%d)", function(octal)
      return string.char(tonumber(octal, 8))
    end)
    if at and #at >= #best and vim.startswith(path .. "/", (at:gsub("/*$", "/"))) then
      best, windows = at, kind == "9p" or kind == "drvfs" or kind == "virtiofs"
    end
  end
  list:close()
  return windows
end

--- Why it is not sure that the file at `path` gets into a trash, nil when nothing speaks against it.
---
--- Windows deletes for good, and calls it a success, where a drive has no Recycle Bin. A lib.nvim with
--- `fs.trash.recycle_bin` looks after that itself and leaves the file. For one without, this asks what can be told
--- without starting a program: the file must lie on a drive of its own letter that has the folder of a bin. That says
--- nothing about a bin that is switched off, or too small for the file.
---@param path string absolute path
---@return string|nil why
function M.without_trash(path)
  if pcall(require, "lib.nvim.fs.trash.recycle_bin") then return nil end
  if require("lib.nvim.cross.platform.is_wsl")() then
    return on_windows_drive(vim.uv.fs_realpath(path) or path)
        and "it lies on a drive of Windows, whose Recycle Bin cannot be reached from here"
      or nil
  end
  if not require("lib.nvim.cross.platform.is_windows")() then return nil end
  local real = (vim.uv.fs_realpath(path) or ""):gsub("\\", "/")
  local drive = real:match("^%a:")
  if not drive then return "it lies on no drive of this computer" end -- `//server/share`, also behind a letter
  local file, top = vim.uv.fs_stat(real), vim.uv.fs_stat(drive .. "/")
  local bin = vim.uv.fs_stat(drive .. "/$Recycle.Bin")
  if not (file and top and file.dev == top.dev and bin and bin.type == "directory") then
    return "no Recycle Bin was found on its drive"
  end
end

--- What became of a file that was not deleted, when it is not simply still there.
---@class Images.OrphanLeft
---@field changed? boolean  it is not the file that was looked at
---@field at? string        where it lies now, when that is another place

--- What to do about a file that was not moved or deleted, to go behind the message about it ("" for nothing).
---@param path string
---@param left? Images.OrphanLeft
---@return string
function M.advice(path, left)
  local command = require("images.config").get().command or "Image"
  if left and left.at then return ("it lies at %s now"):format(left.at) end
  if not vim.uv.fs_lstat(path) then return "" end
  if left and left.changed then return ("left where it is; `:%s orphans` looks again"):format(command) end
  return ("left where it is; `:%s! orphans` deletes for good"):format(command)
end

--- Move an orphaned image file to the trash of the system (`lib.nvim.fs.trash`). There is no way from here to a
--- delete for good: without a trash, or when it fails, the file stays, see `M.without_trash` for Windows.
---@param path string absolute path
---@param stamp string|nil `M.stamp` of the file when it was judged
---@param cb fun(ok: boolean, err: string|nil, left: Images.OrphanLeft|nil) called later, on the main loop
function M.trash(path, stamp, cb)
  local answered = false
  ---@param result? { no_trash?: string, path?: string }  from a lib.nvim that tells it
  local answer = vim.schedule_wrap(function(ok, err, result, changed)
    if answered then return end
    answered = true
    if ok and vim.uv.fs_lstat(path) then
      ok, err = false, "the trash reported success, but the file is still there"
    end
    if ok then return cb(true) end
    local left = { changed = changed }
    local at = type(result) == "table" and result.path or nil
    if
      type(at) == "string" and vim.fs.normalize(at, { expand_env = false }) ~= vim.fs.normalize(path, { expand_env = false })
    then
      left.at = at
    end
    cb(false, (vim.trim(tostring(err or "unknown error")):gsub("%s*[\r\n]+%s*", " ")), left)
  end)
  local why = other_file(path, stamp)
  if why then return answer(false, why, nil, true) end
  why = M.without_trash(path)
  if why then return answer(false, why) end
  local found, trash = pcall(require, "lib.nvim.fs.trash")
  if not found or type(trash) ~= "table" or type(trash.trash) ~= "function" then return answer(false, "lib.nvim has no trash") end
  local ran, err = pcall(trash.trash, path, function(ok, reason, result)
    answer(ok, reason, result)
  end)
  if not ran then answer(false, err) end
end

--- Delete an orphaned image file for good.
---
--- `vim.uv.fs_unlink`'s synchronous form does not raise on failure — it
--- returns `nil, err_name, err_msg`, so a bare `pcall` around it is always
--- `true` regardless of whether the file was actually removed. The real
--- success signal is the call's own return value.
---@param path string absolute path
---@param stamp string|nil `M.stamp` of the file when it was judged
---@return boolean ok
---@return string|nil err
---@return Images.OrphanLeft|nil left
function M.delete(path, stamp)
  local why = other_file(path, stamp)
  if why then return false, why, { changed = true } end
  local call_ok, unlink_ok, err_msg = pcall(vim.uv.fs_unlink, path)
  if not call_ok then return false, tostring(unlink_ok) end
  if not unlink_ok then return false, err_msg or "unknown error" end
  return true
end

return M
