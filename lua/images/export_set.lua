---@module 'images.export_set'
---@brief Which images `:Image export <dir|glob>` puts into one PDF: the matching files, in natural order.

local M = {}

local uv = vim.uv or vim.loop
local is_windows = vim.fn.has("win32") == 1

---More patterns than this are not made of one with `{a,b}` in it: each reads the folders anew.
local MAX_ALTERNATIVES = 256

---Cut `path` into the part that is there by that very name, no pattern, and the rest.
---@param path string
---@return string root absolute, `/`-separated; ends in `/` when something follows
---@return string rest "" when all of `path` is there
local function split_existing(path)
  if is_windows then path = (path:gsub("\\", "/")) end
  local root = is_windows and (path:match("^//[^/]+/[^/]+/+") or path:match("^%a:/+")) or path:match("^/+")
  local rest = path:sub(#(root or "") + 1)
  if not root then
    -- `C:x` on Windows is below the working directory of that drive
    local drive = is_windows and rest:match("^%a:")
    local base = drive and uv.fs_realpath(drive .. ".") or uv.cwd()
    if drive then rest = rest:sub(3) end
    root = vim.fs.normalize(base, { expand_env = false }):gsub("/+$", "") .. "/"
  end
  while rest ~= "" do
    local name, sep, tail = rest:match("^([^/]*)(/*)(.*)$")
    if not uv.fs_stat(root .. name) then break end
    root, rest = root .. name .. sep, tail
  end
  return root, rest
end

---Is `spec` an absolute path that is there as it is, or a glob below a folder with a `$` in its name that is?
---@param spec string
---@return boolean
local function as_it_is(spec)
  if not (spec:match("^[/\\]") or spec:match("^%a:[/\\]")) then return false end
  local root, rest = split_existing(spec)
  return rest == "" or root:find("$", 1, true) ~= nil
end

---`spec` with `~` and `$NAME` expanded, unless it is an absolute path that is there as it is: what a file tree hands
---on, or `:Image export`, whose argument is expanded already.
---@param spec string
---@return string
local function expand(spec)
  -- `normalize` leaves `*` and `[` alone, unlike `expand()`
  return vim.fs.normalize(spec, { expand_env = not as_it_is(spec) })
end

---What `typed` names when it starts with a folder or file really called `$NAME` or `%NAME%`: the absolute path, to be
---expanded no further. nil when there is none, or when the image in that folder is not there.
---@param typed string
---@return string|nil
function M.literal(typed)
  local root, rest = split_existing(typed)
  if not typed:sub(1, #typed - #rest):find("[$%%]") then return nil end
  if rest ~= "" and not rest:find("[*?%[]") then return nil end
  return root .. rest
end

---Does `spec` name a set of files (a glob or a directory) rather than one file?
---@param spec string|nil
---@return boolean
function M.is_set(spec)
  if type(spec) ~= "string" or spec == "" then return false end
  if vim.fn.filereadable(expand(spec)) == 1 then return false end
  if spec:find("[*?%[]") then return true end
  return vim.fn.isdirectory(expand(spec)) == 1
end

---Natural order: `page2.png` before `page10.png`, case ignored, equal keys fall back to plain order so the sort
---is deterministic.
---@param a string
---@param b string
---@return boolean
local function natural_less(a, b)
  local function key(s)
    return (s:lower():gsub("%d+", function(n)
      return ("%012d"):format(tonumber(n) or 0)
    end))
  end
  local ka, kb = key(a), key(b)
  if ka ~= kb then return ka < kb end
  return a < b
end

---Make the extension of a glob's last part match in any case: `*.png` becomes `*.[pP][nN][gG]`, so a glob finds
---`Alpha1.PNG` on a case-sensitive file system (Linux) as it does on Windows and macOS. Only a plain extension of
---letters is rewritten; one that already holds a pattern (`*.p?g`, `*.[pj]*`) is left as written.
---@param pattern string
---@return string
function M.icase_extension(pattern)
  return (
    pattern:gsub("%.(%a+)$", function(ext)
      return "." .. ext:gsub("%a", function(c)
        return "[" .. c:lower() .. c:upper() .. "]"
      end)
    end)
  )
end

---`{a,b}` spelled out: one pattern for each. Braces without a comma are themselves.
---@param pattern string
---@param out string[] gets the patterns, at most one more than `MAX_ALTERNATIVES`
---@return string[] out
local function alternatives(pattern, out)
  local before, list, after = pattern:match("^(.-){([^{}]*,[^{}]*)}(.*)$")
  if not before then
    out[#out + 1] = pattern
    return out
  end
  for _, one in ipairs(vim.split(list, ",", { plain = true })) do
    if #out > MAX_ALTERNATIVES then break end
    alternatives(before .. one .. after, out)
  end
  return out
end

---One part of a glob (no `/` in it) as a regex: `*`, `?`, `[...]`, and `\x` for the character itself.
---@param part string
---@return vim.regex|nil
local function part_regex(part)
  local out, i = {}, 1
  while i <= #part do
    local c = part:sub(i, i)
    local set = c == "[" and part:match("^%[%^?.[^%]]*%]", i)
    if c == "*" then
      out[#out + 1] = "\\.\\*"
    elseif c == "?" then
      out[#out + 1] = "\\."
    elseif set then
      out[#out + 1] = "\\" .. set
      i = i + #set - 1
    elseif c == "\\" then
      i = i + 1
      local escaped = part:sub(i, i)
      out[#out + 1] = (escaped == "" or escaped == "\\") and "\\\\" or escaped
    else
      out[#out + 1] = c
    end
    i = i + 1
  end
  local case = (is_windows or vim.o.fileignorecase) and "\\c" or "\\C"
  local ok, re = pcall(vim.regex, case .. "\\V\\^" .. table.concat(out) .. "\\$")
  return ok and re or nil
end

---The files below `dir` that match `parts` from the `at`-th on. Names are read from the directory and compared; the
---pattern never reaches Neovim's own wildcard expansion.
---@param dir string ends in `/`
---@param parts string[]
---@param at integer
---@param found table<string, true>
---@param done table<string, true> what was looked at already: with several `**` there are many ways to one folder
---@param inside table<string, true> real paths of the folders `**` is in, so a link back is not followed
local function match_parts(dir, parts, at, found, done, inside)
  local key = at .. dir
  if done[key] then return end
  done[key] = true
  local part, last = parts[at], at == #parts
  local deep = part == "**"
  if deep and not last then match_parts(dir, parts, at + 1, found, done, {}) end
  local real = deep and uv.fs_realpath(dir)
  if deep and (not real or inside[real]) then return end
  if real then inside = vim.tbl_extend("force", inside, { [real] = true }) end

  if not deep and not part:find("[*?%[\\]") then
    local path = dir .. part
    if last then
      found[path] = true
    elseif uv.fs_stat(path) then
      match_parts(path .. "/", parts, at + 1, found, done, {})
    end
    return
  end

  local re = not deep and part_regex(part) or nil
  local handle = (deep or re) and uv.fs_scandir(dir)
  while handle do
    local name, kind = uv.fs_scandir_next(handle)
    if not name then break end
    if (name:sub(1, 1) ~= "." or part:sub(1, 1) == ".") and (deep or re:match_str(name)) then
      if last then found[dir .. name] = true end
      if (deep or not last) and kind ~= "file" and (uv.fs_stat(dir .. name) or {}).type == "directory" then
        match_parts(dir .. name .. "/", parts, deep and at or at + 1, found, done, inside)
      end
    end
  end
end

---The image files `spec` names: every file of a directory, or every match of a glob (`**` recurses), kept when its
---extension is one of `extensions`, sorted naturally by full path.
---@param spec string a directory or a glob
---@param extensions string[]|nil defaults to the configured `extensions`
---@return string[] files absolute, `/`-separated
---@return string|nil refused why the glob was not tried
function M.collect(spec, extensions)
  extensions = extensions or require("images.config").get().extensions
  if type(extensions) ~= "table" then extensions = { "png", "jpg", "jpeg", "gif", "webp", "bmp", "svg" } end
  local allowed = {}
  for _, ext in ipairs(extensions) do
    allowed[tostring(ext):lower()] = true
  end

  local root, rest = split_existing(expand(spec))
  ---@type string[]
  local candidates
  if rest == "" and vim.fn.isdirectory(root) == 1 then
    -- a directory is listed, not globbed: a name with `[` or `*` in it is a name here, not a pattern
    local dir = (root:gsub("/+$", ""))
    candidates = vim.tbl_map(function(name)
      return dir .. "/" .. name
    end, vim.fn.readdir(dir))
  else
    local patterns = alternatives(rest, {})
    if #patterns > MAX_ALTERNATIVES then return {}, ("more than %d alternatives in {...}: %s"):format(MAX_ALTERNATIVES, spec) end
    local found = {}
    for _, pattern in ipairs(patterns) do
      -- the extension filter below ignores case; the glob has to as well, or Linux drops `Alpha1.PNG` before it
      match_parts(root, vim.split(M.icase_extension(pattern), "/+"), 1, found, {}, {})
    end
    candidates = rest == "" and { root } or vim.tbl_keys(found)
  end

  local out = {}
  for _, f in ipairs(candidates) do
    local ext = f:match("%.([^./\\]+)$")
    if ext and allowed[ext:lower()] and vim.fn.filereadable(f) == 1 then
      out[#out + 1] = vim.fs.normalize(vim.fn.fnamemodify(f, ":p"), { expand_env = false }) -- a name, no variable
    end
  end
  table.sort(out, natural_less)
  return out
end

---Ask whether an existing file may be replaced by an export. Replaceable, like `confirm`.
---@param path string
---@return boolean
function M.confirm_overwrite(path)
  return vim.fn.confirm(("Overwrite %s?"):format(path), "&Yes\n&No", 2) == 1
end

---Ask whether a large set should really become one PDF. Replaceable (`require("images.export_set").confirm = ...`).
---@param n integer
---@return boolean
function M.confirm(n)
  return vim.fn.confirm(("Export %d images as one PDF?"):format(n), "&Yes\n&No", 2) == 1
end

return M
