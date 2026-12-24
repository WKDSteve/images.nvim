---@module 'images.orphan_index'
---@brief Images of a project that no document refers to, found in the background.
---@description
--- `images.orphans` answers for one buffer and its paste folder. This module answers for a whole
--- folder tree, for a reader that wants to mark the files (a tree view): which images lie in a paste
--- folder and are linked from no document below the root.
---
--- What counts, the same rule as `:Image orphans`, widened from one document to all of them:
---  - a document is a Markdown or HTML file (`DOC_EXTENSIONS`)
---  - a paste folder is `<folder of a document>/<paste.dir>` (the folder itself when `paste.dir` is
---    empty). Only images directly in a paste folder are judged: an image anywhere else may well be
---    unlinked for a good reason (an icon the code loads)
---  - an image is referred to when any document below the root links it: `![alt](target)`,
---    `[text](target)`, a reference definition `[label]: target`, `<img src="target">`, `srcset="target 1x, …"`,
---    relative to the document, absolute, or from the root (`/docs/a.png`); or embeds it the Obsidian way,
---    `![[name.png]]`, which names a file wherever it lies. Remote targets are no files
---
--- Every doubt goes one way: a link that might mean an image counts as one. A badge on an image that
--- is in use would invite deleting it.
---
--- The walk reads folders and documents with the synchronous calls, in slices: after `SLICE_MS` it
--- hands the editor back and goes on a moment later, so a large project costs many short steps and no
--- long one. A walk that hits `MAX_ENTRIES` or a folder it may not read did not see every document and therefore names no orphan
--- at all (`partial`), because a link it did not read would make an image look unlinked. What a
--- document links is kept by its size and time, so the scan after one written document reads that
--- one document and asks the others only whether they changed.
---
--- Not its job: drawing, deleting, deciding when to scan (`images.integrations.tree`).

local M = {}

local uv = vim.uv

---@type table<string, true>
M.DOC_EXTENSIONS = { md = true, markdown = true, mdx = true, qmd = true, rmd = true, html = true, htm = true }

---Folders that are never entered, besides every folder whose name starts with a dot.
---@type table<string, true>
M.SKIP_DIRS = { node_modules = true, target = true, dist = true, build = true }

---A walk stops (and reports `partial`) after this many directory entries.
M.MAX_ENTRIES = 50000

---A document larger than this is not read; the scan is `partial` then.
M.MAX_DOC_BYTES = 2 * 1024 * 1024

---How long one slice of a background scan may run, in milliseconds.
M.SLICE_MS = 8

---@class Images.OrphanIndex.Result
---@field root string                 The folder that was scanned (normalized).
---@field orphans table<string, true> The unreferenced images, by path (`/`, drive letter upper case).
---@field partial boolean             The walk was cut short: `orphans` is empty on purpose.
---@field unreadable? string           The folder that could not be read, when that is why (`partial`).
---@field images integer              Images in paste folders that were judged.
---@field docs integer                Documents whose links were taken (from disk or from the cache).

---One spelling for a path, the one a tree view uses for its keys: `/`-separated, the drive letter in
---upper case, no trailing slash.
M.norm = require("lib.nvim.fs.norm")

local IS_WINDOWS = vim.fn.has("win32") == 1

---The key two spellings of one file share: on Windows the case does not tell files apart.
---@param path string normalized
---@return string
function M.file_key(path)
  return IS_WINDOWS and path:lower() or path
end

---Take `.` and `..` out of a normalized path. A `..` above the top is dropped.
---@param path string
---@return string
function M.collapse(path)
  local head, rest = path:match("^(%a:/)(.*)$")
  if not head then
    head, rest = path:match("^(/)(.*)$")
  end
  if not head then
    head, rest = "", path
  end
  local parts = {}
  for part in rest:gmatch("[^/]+") do
    if part == ".." then
      parts[#parts] = nil
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  return head .. table.concat(parts, "/")
end

---The file a link target names, or nil for what is no local file (a URL, a `data:` image, an anchor).
---The second result is the same target read from the root, for a target that starts with `/`.
---@param target string  as written in the document
---@param doc_dir string normalized
---@param root string    normalized
---@return string|nil path
---@return string|nil from_root
function M.target_path(target, doc_dir, root)
  -- `<path with spaces>` and `path "title"`, also both
  target = require("images.resolve").link_destination(target)
  target = target:gsub("(%.%w+)%s+[\"'].*$", "%1")
  if target == "" or target:match("^%a[%w+.-]*:[^/\\]") or target:match("^%a[%w+.-]+://") or target:sub(1, 1) == "#" then
    -- `scheme:rest` (data:, mailto:) and `scheme://`; a drive letter is one letter followed by a slash
    return nil
  end
  target = target:gsub("[?#].*$", "")
  target = target:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  target = target:gsub("\\", "/")
  if target == "" then return nil end
  if target:match("^%a:/") then return M.collapse(M.norm(target)) end
  if target:sub(1, 1) == "/" then return M.collapse(target), M.collapse(root .. target) end
  if target:sub(1, 1) == "~" then return nil end
  return M.collapse(doc_dir .. "/" .. target)
end

---Every file a link target may mean: what `target_path` reads, and the same target taken literally
---when it holds a `#`, `?` or `%xx`. `![](C#.png)` displays the file of that name, so the image is used.
---@param target string  as written in the document
---@param doc_dir string normalized
---@param root string    normalized
---@return string[]
function M.target_files(target, doc_dir, root)
  local out = {}
  local function add(text)
    local path, from_root = M.target_path(text, doc_dir, root)
    if path then out[#out + 1] = path end
    if from_root then out[#out + 1] = from_root end
  end
  add(target)
  if target:find("[?#%%]") then add((target:gsub("[?#%%]", function(char)
    return ("%%%02X"):format(char:byte())
  end))) end
  return out
end

---The file names a line embeds the Obsidian way (`![[name.png]]`, `[[folder/name.png|alias]]`): the
---last path component, since such a link names a file wherever it lies in the vault.
---@param line string
---@return string[]
function M.wiki_names_in_line(line)
  local out = {}
  if not line:find("[[", 1, true) then return out end
  for inner in line:gmatch("%[%[([^%]]+)%]%]") do
    local target = vim.trim((inner:gsub("[|#].*$", "")))
    local name = target:gsub("\\", "/"):match("([^/]+)$")
    if name then out[#out + 1] = name end
  end
  return out
end

---Every Markdown link target of one line: links (markdown.nvim's scanner when it is there, see
---`images.resolve.links_in_line`) and a reference definition (`[label]: target`).
---@param line string
---@return string[]
function M.targets_in_line(line)
  local out = {}
  local definition = line:match("^%s*%[[^%]]+%]:%s*(.+)$")
  if definition then out[#out + 1] = definition end
  if line:find("](", 1, true) then
    for _, link in ipairs(require("images.resolve").links_in_line(line)) do
      out[#out + 1] = link.target
    end
  end
  return out
end

---No path is longer (an escaped one included); a `data:` image or the text after a forgotten quote is.
local MAX_TARGET_BYTES = 4096

---Every target of the `src` and `srcset` attributes in `text`, which may go over several lines: between
---the name, the `=` and the value, and inside the value. Where a value can be read in more than one way
---(a line break or a comma inside a name), every reading is a target.
---@param text string
---@return string[]
function M.html_targets(text)
  local out = {}
  ---@param target string
  local function add(target)
    target = vim.trim(target)
    if target ~= "" and #target <= MAX_TARGET_BYTES then out[#out + 1] = target end
  end

  ---@param value string
  local function add_src(value)
    if not value:find("[\r\n]") then return add(value) end
    -- a browser drops the line break; an editor that wrapped the line put it where a space was, or
    -- indented what follows
    local parts = {}
    for part in value:gmatch("[^\r\n]+") do
      parts[#parts + 1] = vim.trim(part)
    end
    add((value:gsub("[\r\n]", "")))
    add(table.concat(parts))
    add(table.concat(parts, " "))
  end

  ---`a.png 1x, b.png 2x`: a target runs to the next space, so it may hold commas (`a,b.png 1x`), and
  ---`a.png,b.png` is meant as two. A name with spaces is wrong there, but it names the file all the same.
  ---@param value string
  local function add_srcset(value)
    for word in value:gmatch("%S+") do
      add((word:gsub("^,+", ""):gsub(",+$", "")))
    end
    for entry in value:gsub("[\r\n]", " "):gmatch("[^,]+") do
      add(entry)
      add((vim.trim(entry):gsub("%s[%d.]+[wxh]$", "")))
    end
  end

  -- HTML names have no case. The search goes on right behind the `=`, not behind the value: a forgotten
  -- quote must not swallow the attributes after it.
  local from = 1
  while true do
    local _, name_end = text:find("[sS][rR][cC]", from)
    if not name_end then return out end
    local _, set_end = text:find("^[sS][eE][tT]", name_end + 1)
    local _, equals = text:find("^%s*=%s*", (set_end or name_end) + 1)
    if equals then
      local quote = text:match("^[\"']", equals + 1)
      local value
      if quote then
        local close = text:find(quote, equals + 2, true)
        value = close and text:sub(equals + 2, close - 1)
      else
        -- HTML needs no quotes around a value without spaces
        value = text:match("^[^%s\"'>]+", equals + 1)
      end
      if value then (set_end and add_srcset or add_src)(value) end
    end
    from = (equals or name_end) + 1
  end
end

---Every link target in `text`, a whole document.
---@param text string
---@return string[]
function M.targets_in_text(text)
  local out = M.html_targets(text)
  for line in text:gmatch("[^\r\n]+") do
    vim.list_extend(out, M.targets_in_line(line))
  end
  return out
end

---What a document links, kept between scans: a scan after one written document then reads that one
---document again and only asks the others for their size and time.
---@class Images.OrphanIndex.DocLinks
---@field size integer
---@field sec integer
---@field nsec integer
---@field paths string[]  the files it links (keys as `file_key` makes them)
---@field names string[]  the file names it embeds the Obsidian way, lower case

---Per scanned root: a link from the root (`/docs/a.png`) is resolved against it, so the links of one
---document are another list below another root. A tree view scans one root per tree it shows.
---@type table<string, table<string, Images.OrphanIndex.DocLinks>>  root -> document -> its links
local caches = {}

---How many documents the scans read from disk so far (specs: a scan of an unchanged project reads none).
M.stats = { docs_read = 0 }

---Forget what the documents linked: below `root`, or below every root without one. A changed
---`paste.dir` needs no call (the links of a document do not depend on it); a reader that stops
---scanning a root calls it so that the links of that project are not kept for good.
---@param root? string
function M.clear_cache(root)
  if root == nil then
    caches = {}
  else
    caches[M.norm(root)] = nil
  end
end

---What a text links.
---@param text string
---@param doc_dir string
---@param root string
---@return Images.OrphanIndex.DocLinks links  without the size and time of a file
local function text_links(text, doc_dir, root)
  local links = { paths = {}, names = {} }
  for _, target in ipairs(M.targets_in_text(text)) do
    for _, file in ipairs(M.target_files(target, doc_dir, root)) do
      links.paths[#links.paths + 1] = M.file_key(file)
    end
  end
  for line in text:gmatch("[^\r\n]+") do
    for _, name in ipairs(M.wiki_names_in_line(line)) do
      links.names[#links.names + 1] = name:lower()
    end
  end
  return links
end

---The links of the document at `path`, from the cache when the file is as large and as old as it was.
---@param path string
---@param doc_dir string
---@param root string
---@param cache table<string, Images.OrphanIndex.DocLinks>  the documents of this root
---@return Images.OrphanIndex.DocLinks|nil links  nil: too large or unreadable
local function doc_links(path, doc_dir, root, cache)
  local st = uv.fs_stat(path)
  if not st or st.size > M.MAX_DOC_BYTES then return nil end
  local known = cache[path]
  if known and known.size == st.size and known.sec == st.mtime.sec and known.nsec == st.mtime.nsec then return known end
  local fd = uv.fs_open(path, "r", 292)
  if not fd then return nil end
  local text = uv.fs_read(fd, st.size, 0)
  uv.fs_close(fd)
  if type(text) ~= "string" then return nil end
  M.stats.docs_read = M.stats.docs_read + 1
  local links = text_links(text, doc_dir, root)
  links.size, links.sec, links.nsec = st.size, st.mtime.sec, st.mtime.nsec
  cache[path] = links
  return links
end

---The links in documents that are open with unsaved changes: an image pasted a moment ago is linked
---there and not on disk yet. They count in addition to what the file on disk links.
---@param root string normalized
---@return Images.OrphanIndex.DocLinks[]
local function unsaved_links(root)
  local out = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified and vim.bo[buf].buftype == "" then
      local path = M.norm(vim.api.nvim_buf_get_name(buf))
      local ext = (path:match("%.([%w]+)$") or ""):lower()
      if M.DOC_EXTENSIONS[ext] and vim.startswith(M.file_key(path), M.file_key(root):gsub("/*$", "/")) then
        local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
        out[#out + 1] = text_links(text, path:match("^(.*)/[^/]+$") or root, root)
      end
    end
  end
  return out
end

---The scan as a coroutine body: `pause()` is called between steps and may yield.
---@param root string
---@param pause fun()
---@return Images.OrphanIndex.Result
local function run(root, pause)
  root = M.norm(root)
  local resolve = require("images.resolve")
  local sub = require("images.config").get().paste.dir
  sub = type(sub) == "string" and sub:gsub("\\", "/"):gsub("^/+", ""):gsub("/+$", "") or ""

  ---@type table<string, string[]>  folder -> the images directly in it
  local images_in = {}
  local docs, real_docs, entries, partial = {}, {}, 0, false
  local unreadable ---@type string|nil
  local queue, head = { root }, 1
  while queue[head] do
    local dir = queue[head]
    head = head + 1
    local handle, _, why = uv.fs_scandir(dir)
    -- A folder that may not be read can hold the document that links an image. One that is gone cannot.
    if not handle and why ~= "ENOENT" and why ~= "ENOTDIR" then
      partial, unreadable = true, dir
    end
    while handle do
      local name, kind = uv.fs_scandir_next(handle)
      if not name then break end
      entries = entries + 1
      if entries > M.MAX_ENTRIES then
        partial = true
        break
      end
      local path = dir .. "/" .. name
      if kind == "directory" then
        -- a link to a folder is not followed: it may point back up
        if name:sub(1, 1) ~= "." and not M.SKIP_DIRS[name] then queue[#queue + 1] = path end
      elseif kind == "file" then
        local ext = (name:match("%.([%w]+)$") or ""):lower()
        if M.DOC_EXTENSIONS[ext] then
          docs[#docs + 1] = path
        elseif resolve.is_image(name) then
          local list = images_in[dir] or {}
          images_in[dir] = list
          list[#list + 1] = path
        end
      elseif kind == "link" and M.DOC_EXTENSIONS[(name:match("%.([%w]+)$") or ""):lower()] then
        -- a linked document is read where the link lies and where the file lies: its relative links may
        -- mean either. A link that leads nowhere holds no links.
        local _, _, lost = uv.fs_stat(path)
        if lost ~= "ENOENT" and lost ~= "ELOOP" then
          docs[#docs + 1] = path
          real_docs[#real_docs + 1] = uv.fs_realpath(path)
        end
      end
    end
    if partial then break end
    pause()
  end

  local listed = {}
  for _, doc in ipairs(docs) do
    listed[doc] = true
  end
  for _, real in ipairs(real_docs) do
    real = M.norm(real)
    if not listed[real] then
      listed[real] = true
      docs[#docs + 1] = real
    end
  end

  local cache = caches[root] or {}
  caches[root] = cache
  local referenced, referenced_names, paste_dirs, read = {}, {}, {}, 0
  local seen = {}
  if not partial then
    for _, doc in ipairs(docs) do
      local doc_dir = doc:match("^(.*)/[^/]+$") or root
      paste_dirs[sub ~= "" and M.collapse(doc_dir .. "/" .. sub) or doc_dir] = true
      local links = doc_links(doc, doc_dir, root, cache)
      if not links then
        -- too large or unreadable: its links are unknown
        partial = true
        break
      end
      seen[doc] = true
      read = read + 1
      for _, path in ipairs(links.paths) do
        referenced[path] = true
      end
      for _, name in ipairs(links.names) do
        referenced_names[name] = true
      end
      pause()
    end
  end
  if not partial then
    -- documents that are gone leave the cache
    for doc in pairs(cache) do
      if not seen[doc] then cache[doc] = nil end
    end
  end

  for _, links in ipairs(unsaved_links(root)) do
    for _, path in ipairs(links.paths) do
      referenced[path] = true
    end
    for _, name in ipairs(links.names) do
      referenced_names[name] = true
    end
  end

  local orphans, judged = {}, 0
  if not partial then
    for dir in pairs(paste_dirs) do
      for _, image in ipairs(images_in[dir] or {}) do
        judged = judged + 1
        local name = image:match("([^/]+)$") or image
        if not referenced[M.file_key(image)] and not referenced_names[name:lower()] then orphans[image] = true end
      end
    end
  end
  return { root = root, orphans = orphans, partial = partial, unreadable = unreadable, images = judged, docs = read }
end

---Scan `root` in one go (specs, and a caller that waits anyway).
---@param root string
---@return Images.OrphanIndex.Result
function M.scan_sync(root)
  return run(root, function() end)
end

---Scan `root` in the background: slices of `SLICE_MS` on the main loop, `on_done(result)` at the end.
---The returned function cancels the scan (`on_done` is then never called).
---@param root string
---@param on_done fun(result: Images.OrphanIndex.Result)
---@return fun() cancel
function M.scan(root, on_done)
  local cancelled = false
  local started = uv.hrtime()
  local co = coroutine.create(function()
    return run(root, function()
      if (uv.hrtime() - started) / 1e6 >= M.SLICE_MS then coroutine.yield() end
    end)
  end)
  local function step()
    if cancelled then return end
    started = uv.hrtime()
    local ok, result = coroutine.resume(co)
    if not ok then
      -- a scan that failed names no orphan; the reader keeps what it had
      return
    end
    if coroutine.status(co) == "dead" then
      on_done(result)
    else
      vim.defer_fn(step, 1)
    end
  end
  vim.schedule(step)
  return function()
    cancelled = true
  end
end

return M
