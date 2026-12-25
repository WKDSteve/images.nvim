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
---  - an image whose name a document may put together (`${name}.png`, a search for `*.png`) counts as referred to
---  - an image is referred to when any document below the root links it: `![alt](target)`,
---    `[text](target)`, a reference definition `[label]: target`, `<img src="target">`, `srcset="target 1x, …"`,
---    relative to the document, absolute, or from the root (`/docs/a.png`); or embeds it the Obsidian way,
---    `![[name.png]]`, which names a file wherever it lies
---  - and when its name stands anywhere in the text of a document or of any other file that is no binary
---    one (`BINARY_EXTENSIONS`, `is_binary`), plain or encoded, in any case; as the argument of a TeX command also without its extension
---
--- One thing is no reference: a link in Markdown or HTML that leads to another file of the same name, which exists.
--- A link that leads to no file (`$WIKI/a.png`, a path of the published site, a folder that was moved) says
--- nothing about which file it means: an image of the same name counts as linked then.
---
--- Every doubt goes one way: a link that might mean an image counts as one. A badge on an image that
--- is in use would invite deleting it.
---
--- The walk reads folders and documents with the synchronous calls, in slices: after `SLICE_MS` it
--- hands the editor back and goes on a moment later, so a large project costs many short steps and no
--- long one. A walk that hits `MAX_ENTRIES`, a folder it may not read or a link to a folder it does not reach otherwise
--- did not see every document and therefore names no orphan
--- at all (`partial`), because a link it did not read would make an image look unlinked. What a
--- document links is kept by its size and time, so the scan after one written document reads that
--- one document and asks the others only whether they changed.
---
--- Not its job: drawing, deleting, deciding when to scan (`images.integrations.tree`).

local M = {}

local uv = vim.uv

---@type table<string, true>
M.DOC_EXTENSIONS = { md = true, markdown = true, mdx = true, qmd = true, rmd = true, html = true, htm = true }

---Documents in which every name of an image counts, also in a link that leads to another file of this name: what they
---link goes through imports, components and code chunks, and those can mean any path (`import x from "@/a.png"`).
---@type table<string, true>
M.CODE_DOCUMENTS = { mdx = true, qmd = true, rmd = true }

---TeX: the name of an image stands without its extension anywhere (`\newcommand{\fig}{plot}`). In any other file that
---counts as the argument of a command only.
---@type table<string, true>
M.TEX_EXTENSIONS = {}
for ext in ("tex latex ltx rnw snw rtex sty cls dtx tikz pgf ctx mkiv mkxl"):gmatch("%S+") do
  M.TEX_EXTENSIONS[ext] = true
end

---Files that are not opened. Any other file is searched for the names of images, whatever its extension, unless its
---first bytes show that it is no text (`is_binary`): an extension is missing here at the price of one short read, and
---nothing that might name an image is missed.
---@type table<string, true>
M.BINARY_EXTENSIONS = {}
for ext in
  (
    "zip gz tgz bz2 tbz2 xz txz zst lz4 7z rar tar jar war apk deb rpm dmg iso "
    .. "ttf otf ttc woff woff2 eot "
    .. "mp3 wav ogg oga opus flac m4a aac mp4 m4v mkv webm mov avi wmv flv "
    .. "pdf docx xlsx pptx odt ods odp epub mobi "
    .. "png jpg jpeg jpe jfif gif webp avif heic heif bmp ico icns tif tiff psd xcf jxl jp2 "
    .. "exe dll so dylib pyc pyo class wasm sqlite sqlite3"
  ):gmatch("%S+")
do
  M.BINARY_EXTENSIONS[ext] = true
end

---Whether a file with this extension can refer to an image.
---@param ext string lower case, without the dot; "" for none
---@return boolean
function M.is_document(ext)
  return not M.BINARY_EXTENSIONS[ext]
end

---Folders with the name of one that holds what was installed or built. They are not entered when git ignores them, or
---without a repository; otherwise what lies there belongs to the project (`docs/build/y.md`). An image in there is never
---judged, it may be made anew by the next build.
---@type table<string, true>
M.SKIP_DIRS = { node_modules = true, target = true, dist = true, build = true }

---Those among them that are not entered in any case, for their size. One that git does not ignore makes the walk partial.
---@type table<string, true>
M.NEVER_DIRS = { node_modules = true }

---Dot folders that are not entered either: version control and tools keep their own things there. Any other
---one is, `.github` holds documents.
---@type table<string, true>
M.SKIP_HIDDEN = {
  [".git"] = true,
  [".hg"] = true,
  [".svn"] = true,
  [".jj"] = true,
  [".cache"] = true,
  [".venv"] = true,
  [".tox"] = true,
  [".direnv"] = true,
}

---A walk stops (and reports `partial`) after this many directory entries.
M.MAX_ENTRIES = 50000

---A file larger than this is not read as a whole. Data (`PART_EXTENSIONS`) is searched for names in parts. Any other
---text of that size ends the search and nothing is an orphan: its links, includes and variables cannot be told from
---parts.
M.MAX_DOC_BYTES = 16 * 1024 * 1024

---Files that hold nothing but lines of data, where a name is written out.
---@type table<string, true>
M.PART_EXTENSIONS = {}
for ext in ("log csv tsv sql txt json jsonl ndjson geojson"):gmatch("%S+") do
  M.PART_EXTENSIONS[ext] = true
end

---How long one slice of a background scan may run, in milliseconds.
M.SLICE_MS = 8

---From how many folders the links of one document may start: its own and those of the links that lead to it. With more
---of them nothing is an orphan.
M.MAX_READINGS = 64

---How often a scan is made in all while the project keeps changing.
M.TRIES = 3

---@class Images.OrphanIndex.Result
---@field root string                 The folder that was scanned (normalized).
---@field orphans table<string, true> The unreferenced images, by path (`/`, drive letter upper case).
---@field partial boolean             The walk was cut short: `orphans` is empty on purpose.
---@field unreadable? string           The folder that could not be read or was not entered, when that is why (`partial`).
---@field linked? string               The link to a folder that was not searched, when that is why (`partial`).
---@field reason? string               Why the walk was cut short, for a message (`partial`).
---@field images integer              Images in paste folders that were judged.
---@field docs integer                Documents whose links were taken (from disk or from the cache).
---@field changed? string              What was gone, or in a `steady` walk changed, before the walk was through (`partial`).
---@field still? fun(): boolean        After a `steady` walk: whether no document was edited in this editor since it began.

---For a caller that asks about folders of its own (`:Image orphans`).
---@class Images.OrphanIndex.Opts
---@field dirs? string[]    Judge the images in these folders (normalized) instead of those in every paste folder. One the walk did not enter makes the result `partial`.
---@field fresh? boolean    Read every document anew, whatever the scans before know of it.
---@field texts? { text: string, dir: string, ext?: string, buf?: integer }[]  Documents besides those on disk: their text, folder and extension, and the buffer the text is from.
---@field steady? boolean   The answer decides about a delete: it holds only when no file and no buffer changed while the walk went on. A link that moves from a document not read yet to one that was read is in neither.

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

---Whether a path or a link leads to another computer. The rule is in `images.share`; here it counts on every system and
---for every such path, the user's own computers too: what is judged here may be deleted.
M.is_network = require("images.share").is_network

---What to say about a project there: its paths are not told apart from those of this computer.
M.NO_NETWORK = "network paths are not supported: "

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
---@param relative? string[]  gets the target, decoded, when it starts from the folder of the document
---@return string|nil path
---@return string|nil from_root
function M.target_path(target, doc_dir, root, relative)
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
  if M.is_network(target) then return nil end
  if target:match("^%a:/") then return M.collapse(M.norm(target)) end
  if target:sub(1, 1) == "/" then return M.collapse(target), M.collapse(root .. target) end
  if target:sub(1, 1) == "~" then return nil end
  if relative then relative[#relative + 1] = target end
  return M.collapse(doc_dir .. "/" .. target)
end

local HTML_ENTITIES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = "\194\160" }
for names, char in pairs({
  ["excl"] = "!",
  ["num"] = "#",
  ["dollar"] = "$",
  ["percnt"] = "%",
  ["lpar"] = "(",
  ["rpar"] = ")",
  ["ast midast"] = "*",
  ["plus"] = "+",
  ["comma"] = ",",
  ["period"] = ".",
  ["sol"] = "/",
  ["colon"] = ":",
  ["semi"] = ";",
  ["equals"] = "=",
  ["quest"] = "?",
  ["commat"] = "@",
  ["lsqb lbrack"] = "[",
  ["bsol"] = "\\",
  ["rsqb rbrack"] = "]",
  ["Hat hat"] = "^",
  ["lowbar UnderBar underbar"] = "_",
  ["grave"] = "`",
  ["lcub lbrace"] = "{",
  ["verbar vert"] = "|",
  ["rcub rbrace"] = "}",
}) do
  for name in names:gmatch("%a+") do
    HTML_ENTITIES[name] = char
  end
end

---@param text string
---@return string
local function unescape_html(text)
  return (
    text:gsub("&([#%w]+);", function(name)
      local code = tonumber(name:match("^#(%d+)$")) or tonumber(name:match("^#[xX](%x+)$") or "", 16)
      if code and code > 0 and code < 0x110000 then return vim.fn.nr2char(code, true) end
      return HTML_ENTITIES[name]
    end)
  )
end

---Every file a link target may mean: what `target_path` reads, and the same target taken literally
---when it holds a `#`, `?` or `%xx`. `![](C#.png)` displays the file of that name, so the image is used.
---@param target string  as written in the document
---@param doc_dir string normalized
---@param root string    normalized
---@param relative? string[]  see `M.target_path`
---@return string[]
function M.target_files(target, doc_dir, root, relative)
  local out = {}
  -- `file:///home/me/a.png`, `file:///C:/a.png`
  target = target:gsub("^%s*[fF][iI][lL][eE]:/*", "/"):gsub("^/(%a:/)", "%1")
  if M.is_network(target) then return out end
  -- the home folder of whoever wrote it: no path here, but the name counts (see the module description)
  if target:match("^~[^/\\]*[/\\]") then target = "./" .. target end
  local function add(text)
    local path, from_root = M.target_path(text, doc_dir, root, relative)
    if path then out[#out + 1] = path end
    if from_root then out[#out + 1] = from_root end
  end
  add(target)
  if target:find("[?#%%]") then add((target:gsub("[?#%%]", function(char)
    return ("%%%02X"):format(char:byte())
  end))) end
  -- `my\_pic.png`, `a&amp;b.png`: the escapes of Markdown and HTML
  if target:find("\\%p") then add((target:gsub("\\(%p)", "%1"))) end
  if target:find("&[#%w]+;") then add(unescape_html(target)) end
  -- `$NAME.png` displays the file the variable leads to when there is none of that name. A variable in a
  -- folder needs nothing: the name counts wherever the link leads.
  if target:find("[$%%][^/\\]*$") then
    local expanded = require("lib.nvim.cross.fs.expand_path")(target)
    if expanded ~= target then add(expanded) end
  end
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
    local function add(target)
      local name = vim.trim(target):gsub("\\", "/"):match("([^/]+)$")
      if name and not vim.tbl_contains(out, name) then out[#out + 1] = name end
    end
    local target = inner:gsub("|.*$", ""):gsub("\\$", "") -- `\|` in a table
    add((target:gsub("#.*$", "")))
    if target:find("#.*%.%w+$") then add(target) end -- `C#.png`
    add(require("lib.nvim.uri").decode((target:gsub("#.*$", ""))))
  end
  return out
end

---Every Markdown link target of one line: links (markdown.nvim's scanner when it is there, see
---`images.resolve.links_in_line`) and a reference definition (`[label]: target`).
---@param line string
---@return string[]
function M.targets_in_line(line)
  local out = {}
  -- also in a quote or a list
  local definition = line:match("%]:%s*(%S.*)$")
  if definition then out[#out + 1] = definition end
  if line:find("](", 1, true) then
    local resolve = require("images.resolve")
    for _, link in ipairs(resolve.links_in_line(line)) do
      out[#out + 1] = link.target
    end
    -- what another scanner leaves out counts all the same
    for _, link in ipairs(resolve.markdown_links(line)) do
      out[#out + 1] = link.target
    end
  end
  return out
end

---No path is longer (an escaped one included); a `data:` image or the text after a forgotten quote is.
local MAX_TARGET_BYTES = 4096

---The readers below go through a whole document, which may be one line of many megabytes (minified HTML).
---Each goes forward only and looks at most `MAX_TARGET_BYTES` ahead, or to the next place it stops at, and
---calls `pause` at every stop, so that a scan in the background stays in its slices.

---Every target of the attributes in `text` that name a file (`src`, `srcset`, `href`, `poster`, `data`), which may go over several lines: between
---the name, the `=` and the value, and inside the value. Where a value can be read in more than one way
---(a line break or a comma inside a name), every reading is a target.
---@param text string
---@param add fun(target: string)
---@param pause fun()
local function html_targets(text, add, pause)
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
      if #word <= MAX_TARGET_BYTES then add((word:gsub("^,+", ""):gsub(",+$", ""))) end
      pause()
    end
    for entry in value:gmatch("[^,]+") do
      if #entry <= MAX_TARGET_BYTES then
        entry = vim.trim((entry:gsub("[\r\n]", " ")))
        add(entry)
        add((entry:gsub("%s[%d.]+[wxh]$", "")))
      end
      pause()
    end
  end

  -- HTML names have no case. The search goes on right behind the `=`, not behind the value: a forgotten
  -- quote must not swallow the attributes after it.
  local from = 1
  while true do
    local at = text:find("=", from, true)
    if not at then return end
    local name_end = at - 1
    while name_end >= from and text:find("^%s", name_end) do
      name_end = name_end - 1
    end
    local name = text:sub(math.max(from, name_end - 9), name_end):lower()
    local set_end = vim.endswith(name, "srcset")
    local equals ---@type integer|nil
    for _, attribute in ipairs({ "src", "srcset", "href", "poster", "data" }) do
      if vim.endswith(name, attribute) then
        _, equals = text:find("^%s*{?%s*", at + 1) -- `src={"a.png"}` in MDX
      end
    end
    if equals then
      local quote = text:match("^[\"']", equals + 1)
      if quote then
        local close = text:find(quote, equals + 2, true)
        if close and set_end then
          add_srcset(text:sub(equals + 2, close - 1))
        elseif close and close - equals <= MAX_TARGET_BYTES then
          add_src(text:sub(equals + 2, close - 1))
        end
      else
        -- HTML needs no quotes around a value without spaces
        -- (`a.src=b.src=…` without a space is a script: no name holds a third `=`)
        local stop = equals
        for _ = 1, 3 do
          stop = stop and text:find("=", stop + 1, true)
        end
        stop = math.min(stop or #text + 1, equals + MAX_TARGET_BYTES) - 1
        local value = text:sub(equals + 1, stop):match("^[^%s\"'>]+")
        if value then (set_end and add_srcset or add_src)(value) end
      end
    end
    from = (equals or at) + 1
    pause()
  end
end

---Call `visit` with what follows every `mark` in `text`, up to the next one.
---@param text string
---@param mark string plain text
---@param pause fun()
---@param visit fun(rest: string)
local function after_each(text, mark, pause, visit)
  local at = text:find(mark, 1, true)
  while at do
    local next_at = text:find(mark, at + 1, true)
    local from = at + #mark
    visit(text:sub(from, math.min((next_at or #text + 1) - 1, from + MAX_TARGET_BYTES)))
    at = next_at
    pause()
  end
end

---Every Markdown link target in `text`: `](target)` and `[label]: target`, the target on the same line or the
---next one, closed or not.
---@param text string
---@param add fun(target: string)
---@param pause fun()
local function markdown_targets(text, add, pause)
  after_each(text, "](", pause, function(rest)
    rest = "(" .. rest
    local _, close = rest:find("^%(%s*<[^<>]*>[^)]*%)")
    if not close then
      _, close = rest:find("^%b()")
    end
    close = close or rest:find(")", 1, true)
    if close then add(rest:sub(2, close - 1)) end
    add(rest:match("^%(%s*([^\r\n%)]+)") or "")
    add(rest:match("^%(%s*([^%s%)]+)") or "")
  end)
  after_each(text, "]:", pause, function(rest)
    local line = rest:match("^%s*([^\r\n]+)") or ""
    add(line)
    add(line:match("^%S+") or "")
  end)
  -- markdown.nvim's scanner knows more, but reads a line as a whole
  if not text:find("](", 1, true) then return end
  local from = 1
  while from <= #text do
    local line = text:sub(from, from + MAX_TARGET_BYTES)
    local stop = line:find("[\r\n]") or #line < MAX_TARGET_BYTES and #line + 1
    if stop then
      for _, target in ipairs(M.targets_in_line(line:sub(1, stop - 1))) do
        add(target)
      end
      from = from + stop
    else
      from = (text:find("\n", from, true) or #text) + 1
    end
    pause()
  end
end

---Every quoted text that ends like the name of a file: `import x from "./a.png"` and `require('./a.png')`, which the
---Markdown of some site generators allows, `<meta content="a.png">`, `load("a.png")` in a script. Between which two
---quotes a name stands is not asked: both sides of each are looked at.
---@param text string
---@param add fun(target: string)
---@param pause fun()
local function quoted_targets(text, add, pause)
  for _, quote in ipairs({ '"', "'" }) do
    local from = text:find(quote, 1, true)
    while from do
      local to = text:find(quote, from + 1, true)
      if not to then break end
      local tail = text:sub(math.max(from + 1, to - 64), to - 1)
      if to - from <= MAX_TARGET_BYTES and (tail:find("%.%w+$") or tail:find("%.%w+[?#]")) then
        add(text:sub(from + 1, to - 1))
      end
      from = to
      pause()
    end
  end
end

---What an extension stands behind when the name before it is put together at run time: `${name}.png`, `{{ x }}.png`,
---`$name.png`, `%name%.png`, `plot%02d.png`, `name + ".png"`, `paste0("plot", i, ".png")`. The result is what is fixed
---of the name.
---@param before string  the text before the extension, lower case
---@param after string  the text behind it
---@param is_code boolean  `$name` and `%name%` are variables (a link in Markdown shows the file they lead to, see `target_files`)
---@return string|nil fixed
local function computed(before, after, is_code)
  -- `.*` first: it finds the last one without trying every place before it
  local start = before:match(".*()[/\\%s\"'`]") or 0
  local token = before:sub(start + 1)
  local fixed = token:match("}([^}]*)$")
  if not fixed and is_code then
    fixed = token:match("%$[%a_][%w_]*([^$]*)$") -- shell, PHP, PowerShell
    local variable, rest_of_name = token:match("%%([%a_][%w_]*)%%([^%%]*)$") -- a batch file, not `%c3%a4`
    if variable and not variable:find("^%x%x$") then fixed = rest_of_name end
  end
  fixed = fixed or token:match("%%0?%d?[dis](.*)$") -- not `%20d`
  if fixed then return fixed end
  -- the end of a name that begins with a quote, and something is joined before it (`+`, `..`, `.`, or `,` in a call)
  if not before:find("^[\"'`]", start) then return nil end
  local rest = before:sub(math.max(1, start - 32), start)
  if rest:find("[%w_%)%]}\"'`]%s*[+.&~]+%s*[\"'`]$") then return token end
  local listed = rest:find(",%s*[\"'`]$")
    and (before:find("paste") or before:find("concat") or before:find("join") or after:find("^.%s*%]%s*%.join"))
  if listed then return token end
end

---The ends of the image names in `text` that are only known when it runs, see `computed`. A search for files
---(`import.meta.glob("./*.{png,jpg}")`, `require.context(…, /\.png$/)`) means every image of its extensions.
---@param lower string  the text, lower case
---@param extensions table<string, true>
---@param pause fun()
---@param add fun(ending: string)
---@param is_code boolean  see `computed`
local function computed_names(lower, extensions, pause, add, is_code)
  for extension in pairs(extensions) do
    local dotted = "." .. extension
    local at = lower:find(dotted, 1, true)
    while at do
      if not lower:find("^%.?%w", at + #dotted) then -- `x.png.part` is no image
        local fixed = computed(lower:sub(math.max(1, at - 128), at - 1), lower:sub(at + #dotted, at + #dotted + 32), is_code)
        if fixed then add(fixed .. dotted) end
      end
      pause()
      at = lower:find(dotted, at + 1, true)
    end
  end
  for _, call in ipairs({ "glob(", "globeager(", "require.context(" }) do
    after_each(lower, call, pause, function(rest)
      local arguments = rest:match("^[^\r\n;]*")
      for word in arguments:gmatch("%w+") do
        if extensions[word] then add("." .. word) end
      end
      if arguments:find("jpe%?g") then
        add(".jpg")
        add(".jpeg")
      end
    end)
  end
end

---What a document links, kept between scans: a scan after one written document then reads that one
---document again and only asks the others for their size and time.
---@class Images.OrphanIndex.DocLinks
---@field size integer
---@field sec integer
---@field nsec integer
---@field targets string[][]  for each link the files it may mean (keys as `file_key` makes them)
---@field names string[]  the file names it embeds the Obsidian way, lower case
---@field stems table<string, true>  last parts of link targets without an extension, lower case
---@field includes string[]  documents it takes in, as written
---@field dir string  the folder its links start from
---@field climbs string[][]  the readings of the links among them that go up, see `climbs_of`

---What is known of a file whose text is searched.
---@class Images.OrphanIndex.TextFile
---@field size integer
---@field sec integer
---@field nsec integer
---@field binary? boolean  it is no text
---@field hits table<string, Images.OrphanIndex.Hit|false>  by file name: whether the text holds it

---Per scanned root: a link from the root (`/docs/a.png`) is resolved against it, so the links of one
---document are another list below another root. A tree view scans one root per tree it shows.
---@type table<string, table<string, Images.OrphanIndex.DocLinks>>  root -> document -> its links
local caches = {}
---The image extensions the links in `caches` were chosen by.
local cached_for = ""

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

---A link that leaves the folder of its document upwards. Where that ends depends on the way the document was reached.
---@class Images.OrphanIndex.Climb
---@field ups integer      how many folders up
---@field rests string[]   the readings of what follows, without `..`

---What a target that starts from the folder of the document means there, when it goes up.
---@param relative string[]  the readings of one target, see `M.target_path`
---@return Images.OrphanIndex.Climb[]
local function climbs_of(relative)
  local out, by_ups = {}, {}
  for _, target in ipairs(relative) do
    local ups, parts = 0, {}
    for part in target:gmatch("[^/]+") do
      if part == ".." and not parts[1] then
        ups = ups + 1
      elseif part == ".." then
        parts[#parts] = nil
      elseif part ~= "." then
        parts[#parts + 1] = part
      end
    end
    if ups > 0 and parts[1] then
      if not by_ups[ups] then
        by_ups[ups] = { ups = ups, rests = {} }
        out[#out + 1] = by_ups[ups]
      end
      table.insert(by_ups[ups].rests, M.file_key(table.concat(parts, "/")))
    end
  end
  return out
end

---The extensions of an image (`extensions` in the setup), lower case.
---@return table<string, true>
local function image_extensions()
  local extensions = require("images.config").get().extensions
  if type(extensions) ~= "table" then extensions = require("images.config.DEFAULTS").extensions end
  local out = {}
  for _, ext in ipairs(extensions) do
    if type(ext) == "string" then out[ext:lower()] = true end
  end
  return out
end

---What a text links. Only what can be an image is kept.
---@param text string
---@param doc_dir string
---@param root string
---@param pause fun()
---@return Images.OrphanIndex.DocLinks links  without the size and time of a file
local function text_links(text, doc_dir, root, pause)
  local links = { targets = {}, names = {}, stems = {}, includes = {}, climbs = {}, dir = doc_dir }
  local images, seen = image_extensions(), {}
  ---@param name string
  local function is_image(name)
    return images[(name:match("%.(%w+)%s*$") or ""):lower()] == true
  end
  ---@param target string
  local function add(target)
    if #target > MAX_TARGET_BYTES then target = target:sub(1, MAX_TARGET_BYTES) end
    if seen[target] then return end
    seen[target] = true
    -- most of a large file is no image: not worth taking apart
    local worth = target:find("%%2[eE]") or target:find("&#", 1, true)
    for ext in target:gmatch("%.(%w+)") do
      worth = worth or images[ext:lower()]
    end
    if not worth then return end
    -- no name holds that many spaces in a row, and the patterns that look for a title try each of them
    target = vim.trim(target):gsub("%s+", function(space)
      return #space > 16 and " " or nil
    end)
    local relative = {}
    local files = vim.tbl_filter(is_image, vim.tbl_map(M.file_key, M.target_files(target, doc_dir, root, relative)))
    if files[1] then links.targets[#links.targets + 1] = files end
    if files[1] and relative[1] and table.concat(relative, "/"):find("..", 1, true) then
      links.climbs[#links.climbs + 1] = relative
    end
  end
  html_targets(text, add, pause)
  markdown_targets(text, add, pause)
  quoted_targets(text, add, pause)
  -- `![](assets/plot)`: Pandoc and Quarto add the extension (`default-image-extension`)
  after_each(text, "](", pause, function(rest)
    local stem = rest:match("^%s*<?[^%s)>]*"):gsub("\\", "/"):match("([^/<]+)$")
    -- without zero bytes (`%00`), which `tolower` refuses and no name holds
    if stem and not stem:find("[.#?]") then
      links.stems[vim.fn.tolower((require("lib.nvim.uri").decode(stem):gsub("%z", "")))] = true
    end
  end)
  -- `{{< include part.md >}}`, `<!--@include: ./part.md-->`, `--8<-- "part.md"`, a `child` of R Markdown: the
  -- links in there are relative to this document then
  for _, mark in ipairs({ "include", "--8<--", "child" }) do
    after_each(text, mark, pause, function(rest)
      local path = rest:gsub("^%s*=%s*c%(", ""):match("^[:=}%s\"']*([^%s\"'<>{}|]+%.%w+)")
      if path then links.includes[#links.includes + 1] = path end
    end)
  end
  after_each(text, "url(", pause, function(rest) -- CSS in a `style`
    add((rest:match("^[^)\r\n]*"):gsub("^%s*[\"']?", ""):gsub("[\"']?%s*$", "")))
  end)
  after_each(text, "[[", pause, function(rest)
    local inner = rest:match("^[^%]]+%]%]")
    for _, name in ipairs(inner and M.wiki_names_in_line("[[" .. inner) or {}) do
      if is_image(name) then links.names[#links.names + 1] = name:lower() end
    end
  end)
  return links
end

---How much of a file tells whether it is text.
local BLOCK_BYTES = 8192

---Whether a file that begins like this is no text. A zero byte alone does not say so: one may stand in a log, and
---UTF-16 is full of them, with or without a mark at its beginning, but on every second place only.
---@param block string
---@return boolean
local function is_binary(block)
  if not block:find("%z") or block:find("^\255\254") or block:find("^\254\255") then return false end
  local even, odd = 0, 0
  for at in block:gmatch("()%z") do
    if at % 2 == 0 then
      even = even + 1
    else
      odd = odd + 1
    end
  end
  if math.min(even, odd) * 20 <= math.max(even, odd) then return false end
  local _, controls = block:gsub("[\1-\8\14-\31]", "")
  return even + odd > #block / 10 or controls > #block / 50
end

---@param path string
---@param size integer
---@param any_kind? boolean  it may be a binary file
---@return string|nil text  nil: unreadable, or read in part
---@return boolean|nil binary  nil as well, but nothing to read
local function read_text(path, size, any_kind)
  local fd = uv.fs_open(path, "r", 292)
  if not fd then return nil end
  local block = any_kind and uv.fs_read(fd, math.min(size, BLOCK_BYTES), 0)
  local binary = type(block) == "string" and is_binary(block)
  local text = not binary and uv.fs_read(fd, size, 0)
  uv.fs_close(fd)
  if binary then return nil, true end
  if type(text) ~= "string" or #text < size then return nil end
  M.stats.docs_read = M.stats.docs_read + 1
  return text
end

---A file that is too large for the memory, read in parts.
---@class Images.OrphanIndex.LargeText
---@field size integer
---@field read fun(from: integer, length: integer): string|nil  nil: not readable, or not to the end of the part

---Read a file in parts. Every part opens it anew: a scan that is cancelled between two leaves nothing open.
---@param path string
---@param size integer
---@param any_kind? boolean  it may be a binary file
---@return Images.OrphanIndex.LargeText|nil text  nil: unreadable
---@return boolean|nil binary  nil as well, but nothing to read
local function open_large(path, size, any_kind)
  local function read(from, length)
    length = math.min(length, size - from + 1)
    local fd = uv.fs_open(path, "r", 292)
    if not fd then return nil end
    local part = uv.fs_read(fd, length, from - 1)
    uv.fs_close(fd)
    if type(part) == "string" and #part == length then return part end
  end
  local block = read(1, BLOCK_BYTES)
  if not block then return nil end
  if any_kind and is_binary(block) then return nil, true end
  M.stats.docs_read = M.stats.docs_read + 1
  return { size = size, read = read }
end

---The links of the document at `path`, from the cache when the file is as large and as old as it was.
---@param path string
---@param doc_dir string
---@param root string
---@param cache table<string, Images.OrphanIndex.DocLinks>  the documents of this root
---@param pause fun()
---@return Images.OrphanIndex.DocLinks|nil links  nil: unreadable
---@return boolean|nil large  nil as well: too large to be read
local function doc_links(path, doc_dir, root, cache, pause)
  local st = uv.fs_stat(path)
  if not st then return nil end
  if st.size > M.MAX_DOC_BYTES then return nil, true end
  local known = cache[path]
  if known and known.size == st.size and known.sec == st.mtime.sec and known.nsec == st.mtime.nsec then return known end
  local text = read_text(path, st.size)
  if not text then return nil end
  local links = text_links(text, doc_dir, root, pause)
  links.size, links.sec, links.nsec = st.size, st.mtime.sec, st.mtime.nsec
  cache[path] = links
  return links
end

---Where the links of a document start from, when what its links mean is certain (see `CODE_DOCUMENTS`).
---@param path string
---@param dir string  the folder of the document
---@return string|nil
local function link_dir(path, dir)
  local ext = (path:match("%.(%w+)$") or ""):lower()
  return M.DOC_EXTENSIONS[ext] and not M.CODE_DOCUMENTS[ext] and dir or nil
end

---What the search calls the file at `path`, nil when it is not below `root`. `root` may be reached by a link
---(`~/notes`, `/tmp` on macOS): the walk names everything by it, and Neovim a buffer by where its folder really is.
---On Windows a buffer keeps the name of the link it was opened by: its folder is resolved then. Not on a share, which
---may be a computer that does not answer.
---@param root string normalized
---@return fun(path: string): string|nil
local function named_below(root)
  local function with_slash(dir)
    return dir:sub(-1) == "/" and dir or dir .. "/"
  end
  local real = uv.fs_realpath(root)
  local tops = { with_slash(root), real and with_slash(M.norm(real)) or nil }
  local function under(path)
    for _, top in ipairs(tops) do
      if vim.startswith(M.file_key(path), M.file_key(top)) then return tops[1] .. path:sub(#top + 1) end
    end
  end
  return function(path)
    local found = under(path)
    if found or vim.startswith(path, "//") then return found end
    local dir, name = path:match("^(.*/)([^/]+)$")
    local folder = dir and uv.fs_realpath(dir)
    return folder and under(with_slash(M.norm(folder)) .. name) or nil
  end
end

---The links in documents that are open with unsaved changes: an image pasted a moment ago is linked
---there and not on disk yet. They count in addition to what the file on disk links.
---@param root string normalized
---@param pause fun()
---@return Images.OrphanIndex.DocLinks[]
---@return Images.OrphanIndex.Source[] texts  the files among them whose text is searched
local function unsaved_links(root, pause)
  local out, texts = {}, {}
  local below = named_below(root)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified and vim.bo[buf].buftype == "" then
      local name = M.norm(vim.api.nvim_buf_get_name(buf))
      local ext = (name:match("%.([%w]+)$") or ""):lower()
      local path = M.is_document(ext) and below(name)
      if path then
        local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
        local dir = path:match("^(.*)/[^/]+$") or root
        if M.DOC_EXTENSIONS[ext] then out[#out + 1] = text_links(text, dir, root, pause) end
        texts[#texts + 1] = { text = text, tex = M.TEX_EXTENSIONS[ext], dir = link_dir(path, dir) }
      end
    end
  end
  return out, texts
end

---What tells whether a file or folder is as it was.
---@param path string
---@return string
local function state_of(path)
  local st = uv.fs_stat(path)
  if not st then return "gone" end
  return ("%d:%d:%d:%d:%d"):format(st.size, st.mtime.sec, st.mtime.nsec, st.ctime.sec, st.ctime.nsec)
end

---The state of every document below `root` that is open here.
---@param root string normalized
---@param opts Images.OrphanIndex.Opts
---@return table<integer, integer> ticks  by buffer
local function open_documents(root, opts)
  local ticks = {}
  local below = named_below(root)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" then
      local name = M.norm(vim.api.nvim_buf_get_name(buf))
      if M.is_document((name:match("%.([%w]+)$") or ""):lower()) and below(name) then
        ticks[buf] = vim.api.nvim_buf_get_changedtick(buf)
      end
    end
  end
  for _, extra in ipairs(opts.texts or {}) do
    if extra.buf and vim.api.nvim_buf_is_loaded(extra.buf) then ticks[extra.buf] = vim.api.nvim_buf_get_changedtick(extra.buf) end
  end
  return ticks
end

---Whether two paths lead to one file (a link to the folder, another case on macOS).
---@param a string
---@param b string
---@return boolean
local function same_file(a, b)
  local real_a, real_b = uv.fs_realpath(a), uv.fs_realpath(b)
  return real_a ~= nil and real_b ~= nil and M.file_key(M.norm(real_a)) == M.file_key(M.norm(real_b))
end

---Take out of `orphans` every image that a document links without the extension.
---@param orphans table<string, true>
---@param all_links Images.OrphanIndex.DocLinks[]
local function drop_stems(orphans, all_links)
  for image in pairs(orphans) do
    local stem = vim.fn.tolower(image:match("([^/]+)%.[^./]*$") or "")
    for _, links in ipairs(all_links) do
      if links.stems[stem] then orphans[image] = nil end
    end
  end
end

---Whether a link to one of `files` may mean `image`, which has the name of one of them: it leads to no file, or to
---the image by another way. `/img/a.png` starts at the top of the site, which may be any folder (`public`,
---`static`): also one of several that hold such a file.
---@param image string
---@param files string[]  the readings of one link
---@return boolean
local function may_mean(image, files)
  local there = false
  for _, file in ipairs(files) do
    if vim.endswith(M.file_key(image), file) then return true end
    if uv.fs_stat(file) then
      if same_file(file, image) then return true end
      there = true
    end
  end
  return not there
end

---Take out of `orphans` what a link of the same name may mean: one that leads to no file, or to the image
---by another way.
---@param orphans table<string, true>
---@param all_links Images.OrphanIndex.DocLinks[]
---@param pause fun()
local function drop_doubtful(orphans, all_links, pause)
  ---@type table<string, string[]>  lower case file name -> the images of that name
  local by_name = {}
  for image in pairs(orphans) do
    local name = image:match("([^/]+)$"):lower()
    by_name[name] = by_name[name] or {}
    table.insert(by_name[name], image)
  end
  if not next(by_name) then return end
  for _, links in ipairs(all_links) do
    for _, files in ipairs(links.targets) do
      for _, file in ipairs(files) do
        for _, image in ipairs(by_name[(file:match("([^/]+)$") or ""):lower()] or {}) do
          if may_mean(image, files) then orphans[image] = nil end
        end
      end
      pause()
    end
  end
end

---@class Images.OrphanIndex.Ways
---@field any boolean  whether a link leads to a folder of the project
---The place where the way up from `dir` may part, and how far it goes on from there: the same for many documents.
---@field from fun(dir: string, ups: integer): string, integer
---The folders a link may start from besides that of its document, `ups` folders further up; nil when there are too many.
---@field up fun(dir: string, ups: integer): string[]|nil

---Where `..` leads in a document that is reached through a linked folder. No link is followed: from a folder it goes up
---to the one above it, and to the one above every link that leads to it. That takes in links behind links, and a circle
---comes back to a folder that is known.
---@param inside { path: string, target: string }[]  the links to folders that were read
---@param walked table<string, string>
---@param known_as fun(path: string): string|nil  the name the walk has for a folder that is reached by a link
---@param pause fun()
---@return Images.OrphanIndex.Ways
local function ways_up(inside, walked, known_as, pause)
  local function parent(dir)
    return dir:match("^(.*)/[^/]+$") or dir
  end
  local above = {} ---@type table<string, string[]>  file_key of a folder -> where the links to it lie
  for _, link in ipairs(inside) do
    local key = M.file_key(link.target)
    above[key] = above[key] or {}
    table.insert(above[key], parent(link.path))
  end
  ---@type table<string, { sets: string[][], plain: string[], few: boolean }>
  local memo = {}
  local ways = { any = inside[1] ~= nil }
  function ways.from(dir, ups)
    while ups > 0 and walked[M.file_key(dir)] and not above[M.file_key(dir)] do
      dir, ups = parent(dir), ups - 1
    end
    return dir, ups
  end
  function ways.up(dir, ups)
    if not ways.any then return {} end
    dir, ups = ways.from(dir, ups)
    local known = memo[dir]
    if not known then
      local start = { dir }
      -- a buffer may have the name of the file behind a link
      local real = not walked[M.file_key(dir)] and known_as(dir)
      if real and real ~= dir then start[2] = real end
      known = { sets = { [0] = start }, plain = { [0] = dir }, few = true }
      memo[dir] = known
    end
    for level = #known.sets + 1, ups do
      if not known.few then return nil end
      local set, seen = {}, {}
      local function add(to)
        if not seen[M.file_key(to)] then set[#set + 1] = to end
        seen[M.file_key(to)] = true
      end
      for _, from in ipairs(known.sets[level - 1]) do
        add(parent(from))
        for _, to in ipairs(above[M.file_key(from)] or {}) do
          add(to)
        end
      end
      known.sets[level], known.plain[level] = set, parent(known.plain[level - 1])
      known.few = #set <= M.MAX_READINGS
      pause()
    end
    if #known.sets[ups] > M.MAX_READINGS then return nil end
    return vim.tbl_filter(function(to)
      return to ~= known.plain[ups]
    end, known.sets[ups])
  end
  return ways
end

---Whether a link that goes up may mean `image` in a document that is reached through a linked folder.
---@param image string
---@param climb Images.OrphanIndex.Climb
---@param dir string  the folder of the document
---@param ways Images.OrphanIndex.Ways
---@return boolean|nil  nil: too many folders to start from
local function may_mean_linked(image, climb, dir, ways)
  local starts = ways.up(dir, climb.ups)
  if not starts then return nil end
  for _, start in ipairs(starts) do
    local files = vim.tbl_map(function(rest)
      return M.file_key(start) .. "/" .. rest
    end, climb.rests)
    if may_mean(image, files) then return true end
  end
  return false
end

---Take out of `orphans` what a link that goes up may mean in a document that is reached through a linked folder.
---@param orphans table<string, true>
---@param all_links Images.OrphanIndex.DocLinks[]
---@param ways Images.OrphanIndex.Ways
---@param pause fun()
---@return string|nil dir  too many links lead to this one: nothing is known then
local function drop_linked(orphans, all_links, ways, pause)
  if not ways.any then return nil end
  local by_name = {} ---@type table<string, string[]>
  for image in pairs(orphans) do
    local name = image:match("([^/]+)$"):lower()
    by_name[name] = by_name[name] or {}
    table.insert(by_name[name], image)
  end
  if not next(by_name) then return nil end
  local asked = {} -- many documents link the same
  ---@param climb Images.OrphanIndex.Climb
  ---@param images string[]
  ---@param dir string
  ---@return boolean known
  local function ask(climb, images, dir)
    local from, ups = ways.from(dir, climb.ups)
    local key = ("%s\0%d\0%s"):format(from, ups, table.concat(climb.rests, "\0"))
    if asked[key] then return true end
    asked[key] = true
    for _, image in ipairs(images) do
      if orphans[image] then
        local used = may_mean_linked(image, climb, dir, ways)
        if used == nil then return false end
        if used then orphans[image] = nil end
        pause()
      end
    end
    return true
  end
  for _, links in ipairs(all_links) do
    for _, relative in ipairs(links.climbs) do
      local wanted = false
      for _, target in ipairs(relative) do
        wanted = wanted or by_name[(target:match("([^/]+)/*$") or ""):lower()] ~= nil
      end
      for _, climb in ipairs(wanted and climbs_of(relative) or {}) do
        for _, rest in ipairs(climb.rests) do
          local images = by_name[rest:match("([^/]+)$"):lower()]
          if images and not ask(climb, images, links.dir) then return links.dir end
        end
      end
    end
    pause()
  end
end

---A text that is searched for file names.
---@class Images.OrphanIndex.Source
---@field path? string  the file it is in ...
---@field text? string  ... or the text itself
---@field any_kind? boolean  the file may be a binary one
---@field tex? boolean  search for the name without its extension too
---@field dir? string  (never for a `LargeText`) the folder its links start from: a link to another file of the same name is no hit then

---How much of a text is searched in one step.
local SEARCH_BYTES = 256 * 1024

---How far before a name the beginning of the link is looked for.
local LEAD_BYTES = 512

---What stands right before the target of a link.
local LINK_LEADS = { "%]%(%s*<?$", "%]:%s*<?$", "%f[%w]from%s*[\"']$", "%f[%w]import%s*[\"']$", "%f[%w]require%(%s*[\"']$" }
for _, attribute in ipairs({ "src", "href", "poster", "data" }) do
  LINK_LEADS[#LINK_LEADS + 1] = "%f[%w]" .. attribute .. "%s*=%s*[\"']?$"
end

---The files that the link means whose target ends with the name from `first` to `last`, or nil when the name stands
---somewhere else: in the text, in a shortcode, in a web address.
---@param text string
---@param first integer
---@param last integer
---@param dir string
---@param root string
---@return string[]|nil
local function linked_files(text, first, last, dir, root)
  local before = text:sub(math.max(1, first - LEAD_BYTES), first - 1)
  local start = before:match(".*()[%s\"'`<>()%[%]{}|=]")
  if not start then return nil end
  local lead = before:sub(math.max(1, start - 32), start):lower()
  local is_link = vim.iter(LINK_LEADS):any(function(pattern)
    return lead:find(pattern) ~= nil
  end)
  -- a shortcode looks its file up in folders of its own
  if not is_link or before:find("{[{%%][^}]*$") then return nil end
  local target = before:sub(start + 1) .. text:sub(first, last)
  if target:find("^%a[%w+.-]+:") then return nil end
  return M.target_files(target, dir, root)
end

---The spellings of a file name in a text, lower case: as it is, encoded for a URL, escaped for TeX and HTML.
---@param name string
---@return string[]
local function spellings(name)
  local lower = vim.fn.tolower(name)
  return {
    lower,
    (lower:gsub(" ", "%%20")),
    (lower:gsub(" ", "+")),
    require("lib.nvim.uri").encode(name):lower(),
    require("lib.nvim.uri").encode(lower):lower(),
    (lower:gsub("_", "\\_")),
    (lower:gsub("&", "&amp;")),
    (lower:gsub("'", "\\'")),
    -- Sphinx and MyST choose the format themselves, a shell or a glob takes several
    (lower:gsub("%.[^.]*$", ".*")),
    (lower:gsub("%.[^.]*$", ".{")),
  }
end

---Every argument of a TeX command in `text` that may be the name of a file without its extension
---(`\includegraphics[width=5cm]{img/plot}`), as Markdown, Quarto and notebooks allow it too.
---@param text string  lower case
---@param pause fun()
---@param add fun(stem: string)
local function tex_arguments(text, pause, add)
  if not text:find("\\", 1, true) then return end
  text = text:gsub("\\([_&%%#$])", "%1")
  ---@param argument string
  local function add_argument(argument)
    local function add_path(path)
      add((vim.trim(path):gsub("^[\"']", ""):gsub("[\"']$", ""):gsub("%.$", ""):match("([^/]*)$")))
    end
    add_path(argument)
    if not argument:find("[,=]") then return end
    for part in argument:gmatch("[^,=]+") do -- `\epsfig{file=plot,width=5cm}`
      add_path(part)
    end
  end
  pause()
  -- a command and the bracket that closes an argument, with no other command between them
  local at, close = text:find("\\%a[^\\]-[%]}]")
  while at do
    local stop = math.min((text:find("\\", close, true) or #text + 1) - 1, at + MAX_TARGET_BYTES)
    local rest = text:sub(at + 1, stop)
    local behind = rest:match("^%a+([^%[%]{}]*)[%]}]") -- `{\figures/plot}`
    if behind then add_argument(behind) end
    for argument in rest:gmatch("[%[{]([^%[%]{}]*)[%]}]") do
      add_argument(argument)
    end
    pause()
    at, close = text:find("\\%a[^\\]-[%]}]", stop + 1)
  end
end

---`text` without the ways to write a character in some other form (`\u{28}.png` counts as computed): `%28`, `\u0028`, `\x28`, `\050`, `&#40;`, `&lpar;`,
---and a backslash before a mark (`\/`, `\(`). Also twice over, as in a link inside a JSON string.
---@param text string lower case
---@param pause fun()
---@return string
local function decoded(text, pause)
  local function byte(base)
    return function(digits)
      return (string.char(tonumber(digits, base)):gsub("%z", ""))
    end
  end
  local function char(digits)
    local code = tonumber(digits, 16)
    return code > 0 and code < 0x110000 and vim.fn.nr2char(code, true) or ""
  end
  for _ = 1, 3 do
    local before = text
    if text:find("\\", 1, true) then
      text = text:gsub("\\u(d[89ab]%x%x)\\u(d[c-f]%x%x)", function(high, low)
        return vim.fn.nr2char(0x10000 + (tonumber(high, 16) - 0xD800) * 0x400 + tonumber(low, 16) - 0xDC00, true)
      end)
      text = text:gsub("\\u(%x%x%x%x)", char)
      pause()
      text = text:gsub("\\x(%x%x)", byte(16)):gsub("\\([0-3][0-7][0-7])", byte(8)):gsub("\\(%p)", "%1")
      pause()
    end
    if text:find("%", 1, true) then text = text:gsub("%%(%x%x)", byte(16)) end
    if text:find("&", 1, true) then text = unescape_html(text) end
    pause()
    if text == before then break end
  end
  return text
end

---`text` with one mark in place of every run of characters outside ASCII: what is left of a name is the same then in
---every encoding, composed or decomposed, upper or lower case.
---@param text string
---@return string
local function skeleton(text)
  return (
    text
      :gsub("[%z\1-\127]\204[\128-\191]", "\255") -- a letter and the accent that belongs to it (U+0300 to U+036F)
      :gsub("[%z\1-\127]\205[\128-\175]", "\255")
      :gsub("&%a%w*;", "\255") -- `&ouml;`
      :gsub("[\128-\255]+", "\255")
  )
end

---Whether `text` holds accents or parts of a syllable of their own, as the file names of macOS do.
---@param text string
---@return boolean
local function is_decomposed(text)
  return text:find("\204[\128-\191]") ~= nil
    or text:find("\205[\128-\175]") ~= nil
    or text:find("\227\130[\153\154]") ~= nil -- Japanese
    or text:find("\225[\132-\135]") ~= nil -- Korean
end

---Whether `text` is no UTF-8.
---@param text string
---@param pause fun()
---@return boolean
local function is_foreign(text, pause)
  if not text:find("[\128-\255]") then return false end
  -- a character may be cut in two at either end
  text = text:gsub("^[\128-\191][\128-\191]?[\128-\191]?", ""):gsub("[\194-\244][\128-\191]?[\128-\191]?$", "")
  text = text:gsub("[\194-\223][\128-\191]", " ")
  pause()
  text = text:gsub("[\224-\239][\128-\191][\128-\191]", " "):gsub("[\240-\244][\128-\191][\128-\191][\128-\191]", " ")
  pause()
  return text:find("[\128-\255]") ~= nil
end

---What a search found out about a name: true, or the files that each link with this name may mean (see `may_mean`).
---@alias Images.OrphanIndex.Hit true|string[][]

---Make a search for many file names at once: it stops at every image extension in the text and looks up what
---stands before it, so that its time does not grow with the number of names.
---@param names table<string, true>
---@param root string
---@param pause fun()
---@return fun(source: Images.OrphanIndex.Source, text: string|Images.OrphanIndex.LargeText): table<string, Images.OrphanIndex.Hit>|nil search  answers the names the text holds, nil when a part of it could not be read
local function name_search(names, root, pause)
  ---@class Images.OrphanIndex.Spellings
  ---@field names table<string, table<string, true>>  spelling -> the names it may mean
  ---@field stems table<string, table<string, true>>  the same without the extension
  ---@field lengths table<integer, true>
  ---@return Images.OrphanIndex.Spellings
  local function new_spellings()
    return { names = {}, stems = {}, lengths = {} }
  end
  local longest = 0
  ---@param to Images.OrphanIndex.Spellings
  ---@param spelling string
  ---@param name string
  local function put(to, spelling, name)
    to.names[spelling] = to.names[spelling] or {}
    to.names[spelling][name] = true
    to.lengths[#spelling] = true
    longest = math.max(longest, #spelling)
    local stem = spelling:gsub("%.[^.]*$", "")
    to.stems[stem] = to.stems[stem] or {}
    to.stems[stem][name] = true
  end
  -- as they are; without the characters outside ASCII; and what stands behind the last of these
  local exact, rough, tails = new_spellings(), new_spellings(), new_spellings()
  local extensions = { [".*"] = true, [".{"] = true }
  local odd, decomposed = {}, {} ---@type table<string, true>, table<string, true>  names with characters outside ASCII
  for name in pairs(names) do
    local lower = vim.fn.tolower(name)
    for _, spelling in ipairs(spellings(name)) do
      put(exact, spelling, name)
    end
    extensions[lower:match("%.[^.]*$") or lower] = true
    -- `\u00f6` in a text that is encoded once more
    longest = math.max(longest, 12 * #name)
    if name:find("[\128-\255]") then
      odd[name] = true
      if is_decomposed(name) then decomposed[name] = true end
      local bare = skeleton(lower)
      put(rough, bare, name)
      put(rough, (bare:gsub("%.[^.]*$", ".*")), name)
      -- a letter that is not in Latin-1 may be any bytes, ASCII ones among them
      if name:find("[\196-\244]") then put(tails, (lower:match("[^\128-\255]*$")), name) end
    end
  end
  return function(source, text)
    local found, seen = {}, {} ---@type table<string, Images.OrphanIndex.Hit>, table<string, true>
    ---@param of table<string, true>|nil
    ---@param only? table<string, true>
    local function hit(of, only)
      for name in pairs(of or {}) do
        if not only or only[name] then found[name] = true end
      end
    end
    ---@param of table<string, true>
    ---@param files string[]
    local function hit_link(of, files)
      for name in pairs(of) do
        local key = name .. "\0" .. table.concat(files, "\0")
        if found[name] ~= true and not seen[key] then
          found[name] = found[name] or {}
          table.insert(found[name], files)
        end
        seen[key] = true
      end
    end
    ---Every place in `part` where one of `spelled` stands.
    ---@param part string
    ---@param spelled Images.OrphanIndex.Spellings
    ---@param visit fun(of: table<string, true>, stop: integer, length: integer)
    local function each_name(part, spelled, visit)
      for extension in pairs(extensions) do
        local _, stop = part:find(extension, 1, true)
        while stop do
          for length in pairs(spelled.lengths) do
            local here = length <= stop and spelled.names[part:sub(stop - length + 1, stop)]
            if here then visit(here, stop, length) end
          end
          pause()
          _, stop = part:find(extension, stop + 1, true)
        end
        pause()
      end
    end
    ---What names an image without naming it in full: with a variable, or without its extension.
    ---@param part string
    ---@param spelled Images.OrphanIndex.Spellings
    ---@param only? table<string, true>
    local function indirect(part, spelled, only)
      computed_names(part, image_extensions(), pause, function(ending)
        local bare = only and ending:match("[^\128-\255]*$") or ending
        for name in pairs(only or names) do
          if vim.endswith(vim.fn.tolower(name), bare) then found[name] = true end
        end
      end, source.dir == nil)
      if source.tex then
        for stem, of in pairs(spelled.stems) do
          if part:find(stem, 1, true) then hit(of, only) end
          pause()
        end
      else
        tex_arguments(part, pause, function(stem)
          hit(spelled.stems[stem], only)
        end)
      end
      -- Markdown in a notebook, in a string, in the field of a table
      after_each(part, "](", pause, function(rest)
        local stem = rest:match("^%s*<?[^%s)>]*"):gsub("\\", "/"):match("([^/<]+)$")
        if stem then hit(spelled.stems[stem], only) end
      end)
    end
    local from = 1
    local size = type(text) == "string" and #text or text.size
    while from <= size do
      -- the parts overlap by the longest name and what one place in the text is looked at for (`after_each`), twice
      -- for UTF-16; its zero bytes go, `tolower` refuses them
      local span = SEARCH_BYTES + 2 * (longest + MAX_TARGET_BYTES)
      local written
      if type(text) == "string" then
        written = text:sub(from, from + span - 1)
      else
        written = text.read(from, span)
        if not written then return nil end
      end
      pause()
      local part = vim.fn.tolower((written:gsub("%z", "")))
      pause()
      -- a place in `part` is the same one in the text, which is needed for the case of a path
      local dir = #part == #written and source.dir or nil
      local times = {} ---@type table<string, integer>
      each_name(part, exact, function(here, stop, length)
        for name in pairs(here) do
          times[name] = (times[name] or 0) + 1
        end
        local last = from + stop - 1
        local files = dir and linked_files(text, last - length + 1, last, dir, root)
        if files then
          hit_link(here, files)
        else
          hit(here)
        end
      end)
      indirect(part, exact)

      -- a zero byte: UTF-16. Asked before `tolower`, which writes a byte that is no UTF-8 as a character.
      local foreign = next(odd) ~= nil and (written:find("%z") ~= nil or is_foreign(written, pause))
      local plain = decoded(part, pause)
      if plain ~= part then
        foreign = foreign or next(odd) ~= nil and is_foreign(plain, pause)
        plain = vim.fn.tolower(plain)
        -- a name that stands there more often now was written in a form of its own somewhere
        local again = {} ---@type table<string, integer>
        each_name(plain, exact, function(here)
          for name in pairs(here) do
            again[name] = (again[name] or 0) + 1
            if again[name] > (times[name] or 0) or name:find("[%%&\\]") then found[name] = true end
          end
        end)
        indirect(plain, exact)
      end

      if next(odd) then
        local doubtful = foreign or is_decomposed(plain) or plain:find("&%a%w*;") ~= nil
        local only = doubtful and odd or decomposed
        if next(only) then
          local bare = skeleton(plain)
          pause()
          each_name(bare, rough, function(here)
            hit(here, only)
          end)
          indirect(bare, rough, only)
        end
        if foreign then each_name(plain, tails, function(here)
          hit(here)
        end) end
      end
      from = from + SEARCH_BYTES
      pause()
    end
    return found
  end
end

---Where the cache keeps the names found in a file; its links are under the path itself.
---@param path string
---@param dir? string  see `Images.OrphanIndex.Source`
---@return string
local function names_key(path, dir)
  return path .. (dir and "\0names beside links" or "\0names")
end

---The files that documents take in, to search their text for names: whatever folder their links start from.
---@param docs string[]
---@param all_links Images.OrphanIndex.DocLinks[]  of `docs` in their order, then those of other texts
---@param root string
---@param ways Images.OrphanIndex.Ways
---@return Images.OrphanIndex.Source[]
---@return string|nil dir  too many links lead to this one
local function included(docs, all_links, root, ways)
  local by_name = {} ---@type table<string, string[]>
  local out, seen = {}, {}
  ---@param path string
  local function add(path)
    if not seen[path] then out[#out + 1] = { path = path, any_kind = true } end
    seen[path] = true
  end
  for i, links in ipairs(all_links) do
    for _, target in ipairs(links.includes) do
      if not next(by_name) then
        for _, doc in ipairs(docs) do
          local name = vim.fs.basename(doc):lower()
          by_name[name] = by_name[name] or {}
          table.insert(by_name[name], doc)
        end
      end
      -- a document of that name, since the folder it is looked up in is the program's own business
      for _, doc in ipairs(by_name[vim.fs.basename(target):lower()] or {}) do
        add(doc)
      end
      local doc_dir = docs[i] and docs[i]:match("^(.*)/[^/]+$") or root
      local relative = {}
      local files = M.target_files(target, doc_dir, root, relative)
      for _, climb in ipairs(climbs_of(relative)) do
        local starts = ways.up(doc_dir, climb.ups)
        if not starts then return out, doc_dir end
        for _, start in ipairs(starts) do
          for _, rest in ipairs(climb.rests) do
            files[#files + 1] = start .. "/" .. rest
          end
        end
      end
      for _, path in ipairs(files) do
        local st = uv.fs_stat(path)
        if st and st.type == "file" and M.is_document((path:match("%.(%w+)$") or ""):lower()) then add(path) end
      end
    end
  end
  return out
end

---Take out of `orphans` every image whose name one of `sources` holds.
---@param orphans table<string, true>
---@param sources Images.OrphanIndex.Source[]
---@param root string
---@param cache table<string, Images.OrphanIndex.TextFile>  by path
---@param pause fun()
---@return string|nil unread  a file that could not be read: nothing is known then
---@return string|nil why
local function drop_named(orphans, sources, root, cache, pause)
  ---@type table<string, string[]>  file name -> the images of that name
  local by_name = {}
  for image in pairs(orphans) do
    local name = image:match("([^/]+)$")
    by_name[name] = by_name[name] or {}
    table.insert(by_name[name], image)
  end
  if not next(by_name) then return nil end
  local all = {}
  for name in pairs(by_name) do
    all[name] = true
  end
  local search_all = name_search(all, root, pause)
  for _, source in ipairs(sources) do
    local hits
    if source.path then
      local st, _, lost = uv.fs_stat(source.path)
      -- gone since the walk: it may be on its way to another name, below a folder that was read already
      if not st then return source.path, lost == "ENOENT" and "file gone during the search" or nil end
      local key = names_key(source.path, source.dir)
      local known = cache[key]
      if not known or known.size ~= st.size or known.sec ~= st.mtime.sec or known.nsec ~= st.mtime.nsec then
        known = { size = st.size, sec = st.mtime.sec, nsec = st.mtime.nsec, hits = {} }
      end
      local new = {}
      for name in pairs(all) do
        if known.hits[name] == nil then new[name] = true end
      end
      if next(new) and not known.binary then
        local large = st.size > M.MAX_DOC_BYTES
        local text, binary = (large and open_large or read_text)(source.path, st.size, source.any_kind)
        -- also a document that has grown since its links were read
        if large and text and not M.PART_EXTENSIONS[(source.path:match("%.(%w+)$") or ""):lower()] then
          return source.path, "file too large to be searched"
        end
        -- a search is dear to make: one for all files that are searched for every name
        local search = next(known.hits) == nil and search_all or name_search(new, root, pause)
        local found = text and search(source, text) or binary and {}
        if not found then return source.path end
        known.binary = binary
        for name in pairs(new) do
          known.hits[name] = found[name] or false
        end
        cache[key] = known
      end
      hits = known.hits
    else
      hits = search_all(source, source.text)
    end
    for name, images in pairs(by_name) do
      local hit = hits[name]
      for _, image in ipairs(hit and images or {}) do
        local used = hit == true and image ~= source.path -- an SVG may hold its own name
        for _, files in ipairs(hit ~= true and hit or {}) do
          used = used or may_mean(image, files)
        end
        if used then orphans[image] = nil end
      end
    end
    pause()
  end
end

---The file `image` is a larger edition of, for a screen with more dots: `icon.png` for `icon@2x.png`, `icon@1.5x.png`.
---The system or the program that shows `icon.png` takes it by itself.
---@param image string
---@return string|nil
local function edition_of(image)
  local stem, ext = image:match("^(.*[^/])@%d+%.?%d*[xX](%.[^./]+)$")
  return stem and stem .. ext
end

---The name the walk has for the folder at `path`, by where it really is; nil when it was not read: it lies outside of
---`root` or in a folder that is not entered.
---@param walked table<string, string> file_key of a folder that was read -> the folder
---@param root string                  normalized
---@return fun(path: string): string|nil dir, string|nil target  no target: gone
local function names_of(walked, root)
  -- the walk names its folders by `root`, which may itself be reached by a link
  local top = M.file_key(M.norm(uv.fs_realpath(root) or root))
  local prefix = top:gsub("/*$", "/")
  return function(path)
    local target = uv.fs_realpath(path)
    if not target then return nil end
    target = M.norm(target)
    local key = M.file_key(target)
    if key == top then return root, target end
    if not vim.startswith(key, prefix) then return nil, target end
    return walked[M.file_key(root):gsub("/*$", "/") .. key:sub(#prefix + 1)], target
  end
end

---The scan as a coroutine body: `pause()` is called between steps and may yield.
---Git is asked when all the folders with a name of `SKIP_DIRS` are known, at most once in the project and in each submodule
---that has such a folder.
---@param root string
---@param pause fun()
---@param opts? Images.OrphanIndex.Opts
---@param ask fun(root: string, names: string[]): table<string, true>|nil, string|nil  see `images.ignored`
---@return Images.OrphanIndex.Result
local function run(root, pause, opts, ask)
  opts = opts or {}
  root = M.norm(root)
  if M.is_network(root) then
    local why = M.NO_NETWORK .. root
    return { root = root, orphans = {}, partial = true, unreadable = root, reason = why, images = 0, docs = 0 }
  end
  local resolve = require("images.resolve")
  local sub = require("images.config").get().paste.dir
  sub = type(sub) == "string" and sub:gsub("\\", "/"):gsub("^/+", ""):gsub("/+$", "") or ""

  ---@type table<string, string[]>  folder -> the images directly in it
  local images_in = {}
  local ticks = opts.steady and open_documents(root, opts) or nil
  ---@type table<string, string>  what was read -> its state before that (`steady`)
  local states = {}
  local function remember(path)
    if opts.steady and not states[path] then states[path] = state_of(path) end
  end
  local docs, real_docs, entries, partial = {}, {}, 0, false
  local changed ---@type string|nil
  local unreadable, reason ---@type string|nil, string|nil
  ---@type table<string, string>  file_key of a folder that was read -> the folder
  local walked = {}
  local linked_images, linked_dirs = {}, {}
  ---@type Images.OrphanIndex.Source[]
  local sources = {}
  local queue, head = { root }, 1
  local held = {} ---@type { path: string, name: string, link: boolean }[]
  local asked = {} ---@type table<string, true>  the repositories that were asked
  local built = {} ---@type table<string, true>  the folders in the queue that lie in one of `SKIP_DIRS`
  local refused = {} ---@type string[]
  local modules = {} ---@type string[]  submodules: each has to be asked itself about its folders
  ---@param folder { path: string, name: string, link: boolean }  one that git does not ignore
  local function enter(folder)
    if folder.link then
      linked_dirs[#linked_dirs + 1] = folder.path
    elseif M.NEVER_DIRS[folder.name] then
      refused[#refused + 1] = folder.path
    else
      queue[#queue + 1], built[folder.path] = folder.path, true
    end
  end
  ---The repository that knows about a folder: the innermost submodule around it, or the project.
  ---@param path string
  ---@return string
  local function repository_of(path)
    local at = root
    for _, module in ipairs(modules) do
      if #module > #at and vim.startswith(path, module .. "/") then at = module end
    end
    return at
  end
  ---What to do with the folders found so far that have a name of `SKIP_DIRS`.
  local function sort_out()
    local folders = held
    held = {}
    if not folders[1] or not require("images.ignored").repository(root) then return end
    local order, by_repository = {}, {} ---@type string[], table<string, { path: string, name: string, link: boolean }[]>
    for _, folder in ipairs(folders) do
      local at = repository_of(folder.path)
      if asked[at] then
        -- found in a folder that git does not ignore: entered as well, more is read than has to be
        enter(folder)
      else
        if not by_repository[at] then
          order[#order + 1], by_repository[at] = at, {}
        end
        table.insert(by_repository[at], folder)
      end
    end
    for _, at in ipairs(order) do
      asked[at] = true
      local names = vim.tbl_map(function(folder)
        return folder.path:sub(#at + 2)
      end, by_repository[at])
      local ignored, why = ask(at, names)
      if not ignored then
        partial, unreadable = true, by_repository[at][1].path
        reason = ("git does not say whether it ignores %s: %s"):format(unreadable, why or "?")
        return
      end
      for i, folder in ipairs(by_repository[at]) do
        if not ignored[names[i]] then enter(folder) end
      end
    end
  end
  while queue[head] do
    local dir = queue[head]
    head = head + 1
    remember(dir)
    local handle, _, why = uv.fs_scandir(dir)
    -- A folder that may not be read can hold the document that links an image.
    if not handle and why ~= "ENOENT" and why ~= "ENOTDIR" then
      partial, unreadable, reason = true, dir, "folder not readable: " .. dir
    elseif not handle and dir ~= root then
      -- it may be somewhere else now, below a folder that was read already
      partial, changed, reason = true, dir, "folder gone during the search: " .. dir
    end
    if handle then walked[M.file_key(dir)] = dir end
    while handle do
      local name, kind = uv.fs_scandir_next(handle)
      if not name then break end
      entries = entries + 1
      if entries > M.MAX_ENTRIES then
        partial, reason = true, ("more than %d files and folders below %s"):format(M.MAX_ENTRIES, root)
        break
      end
      local path = dir .. "/" .. name
      if not kind or kind == "unknown" then -- some network file systems do not say
        local st = uv.fs_lstat(path)
        kind = st and st.type
      end
      if kind == "directory" then
        -- a link to a folder is not followed, it may point back up (see `names_of`, `ways_up`)
        if M.SKIP_DIRS[name] then
          held[#held + 1] = { path = path, name = name, link = false }
        elseif not M.SKIP_HIDDEN[name] then
          queue[#queue + 1] = path
          built[path] = built[dir]
        end
      elseif name == ".git" and dir ~= root and require("images.ignored").is_submodule(path) then
        modules[#modules + 1] = dir
      elseif kind == "file" then
        local ext = (name:match("%.([%w]+)$") or ""):lower()
        if M.DOC_EXTENSIONS[ext] then
          docs[#docs + 1] = path
        elseif resolve.is_image(name) then
          local list = images_in[dir] or {}
          images_in[dir] = list
          if not built[dir] then list[#list + 1] = path end
          if ext == "svg" then sources[#sources + 1] = { path = path } end -- it may show another image
        elseif M.is_document(ext) then
          sources[#sources + 1] = { path = path, any_kind = not M.PART_EXTENSIONS[ext], tex = M.TEX_EXTENSIONS[ext] }
        end
      elseif kind == "link" and (uv.fs_stat(path) or {}).type == "directory" then
        if M.SKIP_DIRS[name] then
          held[#held + 1] = { path = path, name = name, link = true }
        elseif not M.SKIP_HIDDEN[name] then
          linked_dirs[#linked_dirs + 1] = path
        end
      elseif kind == "link" and resolve.is_image(name) then
        -- whoever shows the link needs the file behind it
        linked_images[#linked_images + 1] = uv.fs_realpath(path)
        -- and a drawing may show another image, as one that is no link
        if name:lower():match("%.svg$") and uv.fs_stat(path) then sources[#sources + 1] = { path = path } end
      elseif kind == "link" then
        local ext = (name:match("%.([%w]+)$") or ""):lower()
        local st, _, lost = uv.fs_stat(path)
        -- one that leads nowhere holds no text
        local there = st and st.type == "file" or not st and lost ~= "ENOENT" and lost ~= "ELOOP" and lost ~= "ENOTDIR"
        if there and M.DOC_EXTENSIONS[ext] then
          -- a linked document is read where the link lies and where the file lies: its relative links may mean either
          docs[#docs + 1] = path
          real_docs[#real_docs + 1] = uv.fs_realpath(path)
        elseif there and M.is_document(ext) then
          sources[#sources + 1] = { path = path, any_kind = not M.PART_EXTENSIONS[ext], tex = M.TEX_EXTENSIONS[ext] }
        end
      end
    end
    if partial then break end
    pause()
    if not queue[head] then sort_out() end
  end
  if refused[1] and not partial then
    partial, unreadable = true, refused[1]
    reason = ("folder not searched, git does not ignore it: %s%s"):format(
      refused[1],
      refused[2] and (" (and %d more)"):format(#refused - 1) or ""
    )
  end

  local linked ---@type string|nil
  -- No link is followed. A circle ends here, since a target is compared by where it really is.
  local missed, inside = {}, {}
  local known_as = names_of(walked, root)
  for _, path in ipairs(not partial and linked_dirs or {}) do
    local dir, target = known_as(path)
    if dir then
      inside[#inside + 1] = { path = path, target = dir }
    else
      missed[#missed + 1] = { path = path, target = target }
    end
    pause()
  end
  local ways = ways_up(inside, walked, known_as, pause)
  if missed[1] then
    -- the documents behind it may link any image
    local path, target = missed[1].path, missed[1].target
    partial, linked = true, path
    if not target then changed = path end
    reason = ("linked folder not searched: %s -> %s%s"):format(
      path,
      target or "?",
      missed[2] and (" (and %d more)"):format(#missed - 1) or ""
    )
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

  if opts.steady then
    for _, doc in ipairs(docs) do
      remember(doc)
      pause()
    end
    for _, source in ipairs(sources) do
      remember(source.path)
      pause()
    end
  end

  local extensions = vim.tbl_keys(image_extensions())
  table.sort(extensions)
  if table.concat(extensions, ",") ~= cached_for then
    caches, cached_for = {}, table.concat(extensions, ",")
  end
  local cache = not opts.fresh and caches[root] or {}
  if not opts.fresh then caches[root] = cache end
  ---@type Images.OrphanIndex.DocLinks[]
  local all_links = {}
  local referenced, referenced_names, paste_dirs, read = {}, {}, {}, 0
  local seen = {}
  if not partial then
    for _, doc in ipairs(docs) do
      local doc_dir = doc:match("^(.*)/[^/]+$") or root
      paste_dirs[sub ~= "" and M.collapse(doc_dir .. "/" .. sub) or doc_dir] = true
      local links, large = doc_links(doc, doc_dir, root, cache, pause)
      if not links then
        -- its links are unknown
        partial, reason = true, (large and "document too large to be read: " or "document not readable: ") .. doc
        if not large and not uv.fs_stat(doc) then changed = doc end
        break
      end
      seen[doc] = true
      read = read + 1
      sources[#sources + 1] = { path = doc, dir = link_dir(doc, doc_dir) }
      all_links[#all_links + 1] = links
      pause()
    end
  end
  if not partial then
    -- documents that are gone leave the cache
    for _, source in ipairs(sources) do
      seen[names_key(source.path)] = true
      seen[names_key(source.path, source.dir)] = true
    end
    for doc in pairs(cache) do
      if not seen[doc] then cache[doc] = nil end
    end
  end

  local unsaved, unsaved_texts = unsaved_links(root, pause)
  vim.list_extend(all_links, unsaved)
  vim.list_extend(sources, unsaved_texts)
  for _, extra in ipairs(opts.texts or {}) do
    local ext = extra.ext or ""
    sources[#sources + 1] = { text = extra.text, tex = M.TEX_EXTENSIONS[ext], dir = link_dir("." .. ext, extra.dir) }
    all_links[#all_links + 1] = text_links(extra.text, extra.dir, root, pause)
  end
  for _, path in ipairs(linked_images) do
    referenced[M.file_key(M.norm(path))] = true
  end
  for _, links in ipairs(all_links) do
    for _, files in ipairs(links.targets) do
      for _, path in ipairs(files) do
        referenced[path] = true
        -- `ALONGF~1.PNG`: Windows has a second name for a long one, which no other comparison knows
        local real = IS_WINDOWS and path:find("~%d[^/]*$") and uv.fs_realpath(path)
        if real then referenced[M.file_key(M.norm(real))] = true end
      end
      pause()
    end
    for _, name in ipairs(links.names) do
      referenced_names[name] = true
    end
  end

  if opts.dirs then
    paste_dirs = {}
    for _, dir in ipairs(opts.dirs) do
      local known = walked[M.file_key(dir)]
      if known and built[known] and not partial then
        partial, reason = true, "images in a folder for what is built are not judged: " .. known
      elseif known then
        paste_dirs[known] = true
      elseif not partial then
        partial, reason = true, ("folder not searched below %s: %s"):format(root, dir)
      end
    end
  end

  ---@param image string
  local function is_referenced(image)
    return referenced[M.file_key(image)] or referenced_names[(image:match("([^/]+)$") or image):lower()] or false
  end
  local orphans, judged = {}, 0
  local editions, stand_ins = {}, {} ---@type table<string, string>, table<string, true>
  if not partial then
    for dir in pairs(paste_dirs) do
      for _, image in ipairs(images_in[dir] or {}) do
        judged = judged + 1
        orphans[image] = not is_referenced(image) or nil
        editions[image] = orphans[image] and edition_of(image)
      end
    end
    -- the file itself is asked about too, also one that is not there: a link to it may mean the edition
    for _, base in pairs(editions) do
      if not orphans[base] and not is_referenced(base) then
        orphans[base], stand_ins[base] = true, true
      end
    end
    drop_doubtful(orphans, all_links, pause)
    drop_stems(orphans, all_links)
    local crowded = drop_linked(orphans, all_links, ways, pause)
    local more = {} ---@type Images.OrphanIndex.Source[]
    if not crowded and next(orphans) then
      more, crowded = included(docs, all_links, root, ways)
    end
    if crowded then
      orphans, partial, reason = {}, true, "too many linked folders lead to a document: " .. crowded
    end
    if next(orphans) then
      for _, source in ipairs(more) do
        remember(source.path)
        sources[#sources + 1] = source
      end
      local unread, why = drop_named(orphans, sources, root, cache, pause)
      if unread then
        orphans, partial, reason = {}, true, ("%s: %s"):format(why or "file not readable", unread)
        if not uv.fs_stat(unread) then changed = unread end
      end
    end
  end
  for image, base in pairs(editions) do
    if not orphans[base] then orphans[image] = nil end
  end
  for base in pairs(stand_ins) do
    orphans[base] = nil
  end
  local function still()
    return vim.deep_equal(ticks, open_documents(root, opts))
  end
  if opts.steady and next(orphans) then
    -- What is unchanged now was all there at the moment this loop begins: the texts that were read fit together.
    for path, state in pairs(states) do
      if state_of(path) ~= state then
        changed = path
        break
      end
      pause()
    end
    -- and nothing was edited here since, up to the moment the caller gets the answer
    if not changed and not still() then changed = "an open document" end
    if changed then
      orphans, partial, reason = {}, true, "changed while the project was searched: " .. changed
    end
  end
  return {
    root = root,
    orphans = orphans,
    partial = partial,
    unreadable = unreadable,
    linked = linked,
    reason = reason,
    changed = changed,
    still = opts.steady and still or nil,
    images = judged,
    docs = read,
  }
end

---One limit for all that git is asked in a search, also when the search starts over.
---@param ask fun(root: string, names: string[], limit: integer): table<string, true>|nil, string|nil
---@return fun(root: string, names: string[]): table<string, true>|nil, string|nil
local function within_limit(ask)
  local left = require("images.ignored").TIMEOUT_MS
  return function(root, names)
    if left < 1 then return nil, "no answer in time" end
    local began = uv.hrtime()
    local ignored, why = ask(root, names, math.floor(left))
    left = left - (uv.hrtime() - began) / 1e6
    return ignored, why
  end
end

---Scan `root` in one go (specs, and a caller that waits anyway).
---@param root string
---@param opts? Images.OrphanIndex.Opts
---@return Images.OrphanIndex.Result
function M.scan_sync(root, opts)
  return run(root, function() end, opts, within_limit(require("images.ignored").ask))
end

---Scan `root` in the background: slices of `SLICE_MS` on the main loop, `on_done(result)` at the end.
---The returned function cancels the scan (`on_done` is then never called). A scan that fails is `partial`.
---One that met a change (`Result.changed`) starts over, `M.TRIES` times in all.
---@param root string
---@param on_done fun(result: Images.OrphanIndex.Result)
---@param opts? Images.OrphanIndex.Opts
---@return fun() cancel
function M.scan(root, on_done, opts)
  local cancelled = false
  local started = uv.hrtime()
  local waiting = false
  local stop_git ---@type fun()|nil
  local step
  ---Ask git while the editor goes on: the scan sleeps until the answer is there.
  local ask = within_limit(function(at, names, limit)
    local answer ---@type { [1]: table<string, true>|nil, [2]: string|nil }|nil
    stop_git = require("images.ignored").ask_later(at, names, limit, function(ignored, why)
      if answer then return end
      answer = { ignored, why }
      if waiting then
        waiting = false
        step()
      end
    end)
    if not answer then
      waiting = true
      coroutine.yield()
    end
    stop_git = nil
    return answer[1], answer[2]
  end)
  local co = coroutine.create(function()
    local function pause()
      if (uv.hrtime() - started) / 1e6 >= M.SLICE_MS then coroutine.yield() end
    end
    local result
    for _ = 1, M.TRIES do
      result = run(root, pause, opts, ask)
      if not result.changed then break end
      coroutine.yield()
    end
    return result
  end)
  function step()
    if cancelled then return end
    started = uv.hrtime()
    local ok, result = coroutine.resume(co)
    if not ok then
      -- a scan that failed names no orphan, and whoever waits for it hears that
      on_done({
        root = M.norm(root),
        orphans = {},
        partial = true,
        reason = "the search failed: " .. tostring(result),
        images = 0,
        docs = 0,
      })
      return
    end
    if coroutine.status(co) == "dead" then
      on_done(result)
    elseif not waiting then
      vim.defer_fn(step, 1)
    end
  end
  vim.schedule(step)
  return function()
    cancelled = true
    if stop_git then stop_git() end
  end
end

return M
