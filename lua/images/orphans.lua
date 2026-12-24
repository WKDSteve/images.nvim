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
      if index.file_key(dir) == cwd then below_cwd = dir end
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir or parent == "." then return project or below_cwd or doc_dir end
    dir = parent
  end
end

--- Find orphaned images: present in the target directory, but linked by no document of the project
--- (`M.project_root`) and not by the buffer, written or not. How a document is read, and why every doubt
--- keeps an image out of the list: `images.orphan_index`. `:Image orphans` offers to delete what is here, so
--- a project that could not be read to the end has no orphans, only a reason.
---@param buf integer|nil default: current buffer
---@return Images.Orphan[]
---@return string|nil reason why the search could not tell; the list is empty then
---@return string|nil root the folder whose documents were asked
function M.find(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local dir = target_dir(buf)
  if not dir or vim.fn.isdirectory(dir) == 0 then return {} end

  local index = require("images.orphan_index")
  local doc_dir = index.norm(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p:h"))
  local root = M.project_root(doc_dir)
  if require("images.integrations.tree").too_wide(root) then return {}, "no project, too much to search: " .. root, root end

  local extra = {
    text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"),
    dir = doc_dir,
    ext = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":e"):lower(),
  }
  local result = index.scan_sync(root, { dirs = { dir }, fresh = true, texts = { extra } })
  if result.partial then return {}, result.reason or "the project could not be read to the end", root end

  -- what the buffer displays counts too, wherever the resolver found it
  local shown = {}
  for _, target in ipairs(require("images.scan").buffer(buf)) do
    shown[index.file_key(index.collapse(index.norm(target.path)))] = true
  end

  local orphans = {}
  for path in pairs(result.orphans) do
    if not shown[index.file_key(path)] then
      orphans[#orphans + 1] = { path = path, rel = path:sub(#dir + 2), stamp = M.stamp(path) }
    end
  end
  table.sort(orphans, function(a, b)
    return a.rel < b.rel
  end)
  return orphans, nil, root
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

--- How to delete for good, for the message about a file the trash did not take.
---@return string
function M.for_good()
  return ("left where it is; `:%s! orphans` deletes for good"):format(require("images.config").get().command or "Image")
end

--- Move an orphaned image file to the trash of the system (`lib.nvim.fs.trash`). There is no way from here to a
--- delete for good: without a trash, or when it fails, the file stays.
---
--- On Windows the program reports success also where a drive has no Recycle Bin and the file is deleted for good.
--- That is not told apart here.
---@param path string absolute path
---@param stamp string|nil `M.stamp` of the file when it was judged
---@param cb fun(ok: boolean, err: string|nil) called later, on the main loop
function M.trash(path, stamp, cb)
  local answered = false
  local answer = vim.schedule_wrap(function(ok, err)
    if answered then return end
    answered = true
    if ok and vim.uv.fs_lstat(path) then
      ok, err = false, "the trash reported success, but the file is still there"
    end
    if ok then return cb(true) end
    cb(false, (vim.trim(tostring(err or "unknown error")):gsub("%s*[\r\n]+%s*", " ")))
  end)
  local why = other_file(path, stamp)
  if why then return answer(false, why) end
  local found, trash = pcall(require, "lib.nvim.fs.trash")
  if not found or type(trash) ~= "table" or type(trash.trash) ~= "function" then return answer(false, "lib.nvim has no trash") end
  local ran, err = pcall(trash.trash, path, answer)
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
function M.delete(path, stamp)
  local why = other_file(path, stamp)
  if why then return false, why end
  local call_ok, unlink_ok, err_msg = pcall(vim.uv.fs_unlink, path)
  if not call_ok then return false, tostring(unlink_ok) end
  if not unlink_ok then return false, err_msg or "unknown error" end
  return true
end

return M
