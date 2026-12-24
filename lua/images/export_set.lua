---@module 'images.export_set'
---@brief Which images `:Image export <dir|glob>` puts into one PDF: the matching files, in natural order.

local M = {}

---`spec` with `~` and `$NAME` expanded, unless it is an absolute path that is there as it is: what a file tree hands
---on, or `:Image export`, whose argument is expanded already. Of a glob the folders before the first `*` count.
---@param spec string
---@return string
local function expand(spec)
  if spec:match("^[/\\]") or spec:match("^%a:[/\\]") then
    local there = spec:match("^(.*)[/\\][^/\\]*[*?%[]") and spec:match("^([^*?%[]*)[/\\]") or spec
    if there:find("$", 1, true) and vim.uv.fs_stat(there) or vim.uv.fs_stat(spec) then
      return vim.fs.normalize(spec, { expand_env = false })
    end
  end
  -- `normalize` leaves `*` and `[` alone, unlike `expand()`
  return vim.fs.normalize(spec)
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

  local expanded = expand(spec)
  ---@type string[]
  local candidates
  if vim.fn.isdirectory(expanded) == 1 then
    -- a directory is listed, not globbed: a name with `[` or `*` in it is a name here, not a pattern
    local dir = (expanded:gsub("/+$", ""))
    candidates = vim.tbl_map(function(name)
      return dir .. "/" .. name
    end, vim.fn.readdir(dir))
  else
    -- the extension filter below ignores case; the glob has to as well, or Linux drops `Alpha1.PNG` before it
    -- `nosuf`: without it 'wildignore' (often `*.png,*.pdf`) and 'suffixes' silently leave files out
    local pattern = M.icase_extension(expanded)
    -- `glob()` expands a `$NAME` too, and asks a shell about a `$` that stays: it gets `?` for it
    candidates = vim.fn.glob((pattern:gsub("%$", "?")), true, true)
    if pattern:find("$", 1, true) then
      local meant = vim.regex(vim.fn.glob2regpat(pattern))
      candidates = vim.tbl_filter(function(f)
        return meant:match_str((f:gsub("\\", "/"))) ~= nil
      end, candidates)
    end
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

---Ask whether a large set should really become one PDF. Replaceable (`require("images.export_set").confirm = ...`).
---@param n integer
---@return boolean
function M.confirm(n)
  return vim.fn.confirm(("Export %d images as one PDF?"):format(n), "&Yes\n&No", 2) == 1
end

return M
