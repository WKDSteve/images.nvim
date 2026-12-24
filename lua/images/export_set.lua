---@module 'images.export_set'
---@brief Which images `:Image export <dir|glob>` puts into one PDF: the matching files, in natural order.

local M = {}

local uv = vim.uv or vim.loop
local is_windows = vim.fn.has("win32") == 1

---Cut `spec` into the part that exists by that very name, which is a path and no pattern, and the rest. `~` at the
---start and `$VAR` in the rest are replaced; a folder really called `$VAR` comes first.
---@param spec string
---@param expanded? boolean the variables are replaced already
---@return string root absolute, `/`-separated; ends in `/` when a pattern follows
---@return string rest what is left; "" when all of `spec` exists
local function split_existing(spec, expanded)
  if is_windows then spec = (spec:gsub("\\", "/")) end
  if spec == "~" or spec:sub(1, 2) == "~/" then
    spec = vim.fs.normalize(uv.os_homedir() or "~", { expand_env = false }) .. spec:sub(2)
  end
  local root = is_windows and (spec:match("^//[^/]+/[^/]+/+") or spec:match("^%a:/+")) or spec:match("^/+")
  local relative = root == nil
  local rest = spec:sub(#(root or "") + 1)
  root = root or vim.fs.normalize(uv.cwd(), { expand_env = false }):gsub("/+$", "") .. "/"
  local start = root
  while rest ~= "" do
    local name, sep, tail = rest:match("^([^/]*)(/*)(.*)$")
    if not uv.fs_stat(root .. name) then break end
    root, rest = root .. name .. sep, tail
  end
  if rest ~= "" and not expanded then
    local replaced = rest:gsub("%$([%w_]+)", uv.os_getenv)
    if replaced ~= rest then return split_existing((relative and root == start) and replaced or root .. replaced, true) end
  end
  return root, rest
end

---Does `spec` name a set of files (a glob or a directory) rather than one file?
---@param spec string|nil
---@return boolean
function M.is_set(spec)
  if type(spec) ~= "string" or spec == "" then return false end
  local root, rest = split_existing(spec)
  if rest == "" then return vim.fn.isdirectory(root) == 1 end
  return rest:find("[*?%[]") ~= nil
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

---`{a,b}` spelled out: one pattern for each.
---@param pattern string
---@return string[]
local function alternatives(pattern)
  local before, list, after = pattern:match("^(.-){([^{}]*,[^{}]*)}(.*)$")
  if not before then return { pattern } end
  local out = {}
  for _, one in ipairs(vim.split(list, ",", { plain = true })) do
    vim.list_extend(out, alternatives(before .. one .. after))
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
---@param inside table<string, true> real paths of the folders `**` is in, so a link back is not followed
local function match_parts(dir, parts, at, found, inside)
  local part, last = parts[at], at == #parts
  local deep = part == "**"
  if deep and not last then match_parts(dir, parts, at + 1, found, {}) end
  local real = deep and uv.fs_realpath(dir)
  if deep and (not real or inside[real]) then return end
  if real then inside = vim.tbl_extend("force", inside, { [real] = true }) end

  if not deep and not part:find("[*?%[\\]") then
    local path = dir .. part
    if last then
      found[path] = true
    elseif uv.fs_stat(path) then
      match_parts(path .. "/", parts, at + 1, found, {})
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
        match_parts(dir .. name .. "/", parts, deep and at or at + 1, found, inside)
      end
    end
  end
end

---The image files `spec` names: every file of a directory, or every match of a glob (`**` recurses), kept when its
---extension is one of `extensions`, sorted naturally by full path.
---@param spec string a directory or a glob
---@param extensions string[]|nil defaults to the configured `extensions`
---@return string[] files absolute, `/`-separated
function M.collect(spec, extensions)
  extensions = extensions or require("images.config").get().extensions
  if type(extensions) ~= "table" then extensions = { "png", "jpg", "jpeg", "gif", "webp", "bmp", "svg" } end
  local allowed = {}
  for _, ext in ipairs(extensions) do
    allowed[tostring(ext):lower()] = true
  end

  local root, rest = split_existing(spec)
  ---@type string[]
  local candidates
  if rest ~= "" then
    local found = {}
    for _, pattern in ipairs(alternatives(rest)) do
      -- the extension filter below ignores case; the glob has to as well, or Linux drops `Alpha1.PNG` before it
      match_parts(root, vim.split(M.icase_extension(pattern), "/+"), 1, found, {})
    end
    candidates = vim.tbl_keys(found)
  elseif vim.fn.isdirectory(root) == 1 then
    local dir = (root:gsub("/+$", ""))
    candidates = vim.tbl_map(function(name)
      return dir .. "/" .. name
    end, vim.fn.readdir(root))
  else
    candidates = { root }
  end

  local out = {}
  for _, f in ipairs(candidates) do
    local ext = f:match("%.([^./\\]+)$")
    if ext and allowed[ext:lower()] and vim.fn.filereadable(f) == 1 then
      out[#out + 1] = vim.fs.normalize(f, { expand_env = false })
    end
  end
  table.sort(out, natural_less)
  return out
end

---Ask whether a large set should really become one PDF. Replaceable (`require("images.export_set").confirm = ...`).
---@param n integer
---@return boolean
function M.confirm(n)
  return vim.fn.confirm(("Export %d images as one PDF?"):format(n), "&Yes\n&No", 2) == 1
end

return M
