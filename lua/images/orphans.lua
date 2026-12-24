---@module 'images.orphans'
---@brief Find image files in the target directory that no document of the project links.
---@description
--- The counterpart to `images.scan`, which reports unresolvable links — here it
--- is the other way round: files nobody references any more. Every document of
--- the project is asked (`images.orphan_index`), but only the images in the
--- folders pasting uses are judged (`paste.dir`, `paste.existing_dir_names`):
--- those images.nvim writes to itself, and an image anywhere else in the project may well be
--- unlinked for a good reason.

local M = {}

---@class Images.Orphan
---@field path string absolute path
---@field rel string file name, with its folder in front when several were searched

--- The directories pasting may have written to for this document: `paste.dir`
--- below its folder, and every folder beside it that `paste.existing_dir_names`
--- names (`Resources`, in any case), which pasting prefers once it is there.
--- Only those that exist. Normalised, so that path comparisons do not fail on
--- mixed `/`/`\` (see `images.resolve.normalize_path`).
---@param doc_dir string normalized
---@return string[]
local function target_dirs(doc_dir)
  local index = require("images.orphan_index")
  local sub = require("images.config").get().paste.dir or ""
  -- `./assets` and `assets/` name the folder `assets`: the paths built from it are compared as text
  local dirs = { index.norm(index.collapse(index.norm((sub ~= "") and (doc_dir .. "/" .. sub) or doc_dir))) }
  local names = index.resource_names()
  for name in vim.fs.dir(doc_dir) do
    local dir = doc_dir .. "/" .. name
    if names[name:lower()] and index.file_key(dir) ~= index.file_key(dirs[1]) then dirs[#dirs + 1] = dir end
  end
  return vim.tbl_filter(function(dir)
    return vim.fn.isdirectory(dir) == 1
  end, dirs)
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
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return {} end
  local index = require("images.orphan_index")
  local doc_dir = index.norm(vim.fn.fnamemodify(name, ":p:h"))
  local dirs = target_dirs(doc_dir)
  if #dirs == 0 then return {} end

  local root = M.project_root(doc_dir)
  if require("images.integrations.tree").too_wide(root) then return {}, "no project, too much to search: " .. root, root end

  local extra = {
    text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"),
    dir = doc_dir,
    ext = vim.fn.fnamemodify(name, ":e"):lower(),
  }
  local result = index.scan_sync(root, { dirs = dirs, fresh = true, texts = { extra } })
  if result.partial then return {}, result.reason or "the project could not be read to the end", root end

  -- what the buffer displays counts too, wherever the resolver found it
  local shown = {}
  for _, target in ipairs(require("images.scan").buffer(buf)) do
    shown[index.file_key(index.collapse(index.norm(target.path)))] = true
  end

  local orphans = {}
  for path in pairs(result.orphans) do
    local dir, file = path:match("^(.*)/([^/]+)$")
    -- with several folders the name alone does not say which one
    local rel = #dirs > 1 and vim.fs.basename(dir) .. "/" .. file or file
    if not shown[index.file_key(path)] then orphans[#orphans + 1] = { path = path, rel = rel } end
  end
  table.sort(orphans, function(a, b)
    return a.rel < b.rel
  end)
  return orphans, nil, root
end

--- Delete an orphaned image file.
---
--- `vim.uv.fs_unlink`'s synchronous form does not raise on failure — it
--- returns `nil, err_name, err_msg`, so a bare `pcall` around it is always
--- `true` regardless of whether the file was actually removed. The real
--- success signal is the call's own return value.
---@param path string absolute path
---@return boolean ok
---@return string|nil err
function M.delete(path)
  local call_ok, unlink_ok, err_msg = pcall(vim.uv.fs_unlink, path)
  if not call_ok then return false, tostring(unlink_ok) end
  if not unlink_ok then return false, err_msg or "unknown error" end
  return true
end

return M
