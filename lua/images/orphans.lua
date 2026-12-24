---@module 'images.orphans'
---@brief Find image files in the target directory that no link points to.
---@description
--- The counterpart to `images.scan`, which reports unresolvable links — here it
--- is the other way round: files nobody references any more. Only the
--- configured `paste.dir` is considered, not the whole tree: it is the one
--- directory images.nvim writes to itself, and an image anywhere else in the
--- project may well be unlinked for a good reason.

local M = {}

---@class Images.Orphan
---@field path string absolute path
---@field rel string path relative to the target directory

--- Determine the target directory the same way pasting does (document
--- directory + `paste.dir`). Normalised, so that path comparisons in `M.find`
--- do not fail on mixed `/`/`\` (see `images.resolve.normalize_path`).
---@param buf integer
---@return string|nil
local function target_dir(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return nil end
  local resolve = require("images.resolve")
  local doc_dir = resolve.normalize_path(vim.fn.fnamemodify(name, ":p:h"))
  local sub = require("images.config").get().paste.dir or ""
  -- `./assets` and `assets/` name the folder `assets`: the paths built from it are compared as text
  return require("images.orphan_index").collapse(resolve.normalize_path((sub ~= "") and (doc_dir .. "/" .. sub) or doc_dir))
end

--- List image files in `dir`. Not recursive — the paste target is a flat
--- directory, not a tree.
---@param dir string already normalised (see `target_dir`)
---@return string[]
---@return boolean readable
local function list_images(dir)
  local out = {}
  local resolve = require("images.resolve")
  local handle = vim.uv.fs_scandir(dir)
  if not handle then return out, false end
  while true do
    local name, kind = vim.uv.fs_scandir_next(handle)
    if not name then break end
    if kind == "file" and resolve.is_image(name) then out[#out + 1] = dir .. "/" .. name end
  end
  return out, true
end

--- What the buffer links: files (`keys`) and the names it embeds the Obsidian way
--- (`names`, lower case). Read the way the tree view's index reads a document
--- (`images.orphan_index`: `<img src>`, `srcset`, reference definitions, `%20`), plus what the
--- buffer displays. Every doubt goes one way: `:Image orphans` offers to delete.
---@param buf integer
---@return table<string, true> keys
---@return table<string, true> names
local function referenced_in(buf)
  local index = require("images.orphan_index")
  local keys, names = {}, {}
  for _, target in ipairs(require("images.scan").buffer(buf)) do
    keys[index.file_key(index.collapse(target.path))] = true
  end
  local cwd = index.norm(vim.fn.getcwd())
  local doc_dir = index.norm(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p:h"))
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for _, target in ipairs(index.targets_in_text(table.concat(lines, "\n"))) do
    for _, base in ipairs({ doc_dir, cwd }) do
      for _, file in ipairs(index.target_files(target, base, cwd)) do
        keys[index.file_key(file)] = true
      end
    end
  end
  for _, line in ipairs(lines) do
    for _, name in ipairs(index.wiki_names_in_line(line)) do
      names[name:lower()] = true
    end
  end
  return keys, names
end

--- Find orphaned images: present in the target directory but referenced by no
--- link in the buffer.
---@param buf integer|nil default: current buffer
---@return Images.Orphan[]
---@return string|nil unreadable the target directory, when it could not be read
function M.find(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local dir = target_dir(buf)
  if not dir or vim.fn.isdirectory(dir) == 0 then return {} end

  local file_key = require("images.orphan_index").file_key
  local referenced, names = referenced_in(buf)

  local images, readable = list_images(dir)
  if not readable then return {}, dir end
  local orphans = {}
  for _, path in ipairs(images) do
    local rel = path:sub(#dir + 2)
    if not referenced[file_key(path)] and not names[rel:lower()] then orphans[#orphans + 1] = { path = path, rel = rel } end
  end
  table.sort(orphans, function(a, b)
    return a.rel < b.rel
  end)
  return orphans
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
