---@module 'images.resolve'
---@brief Find image targets in the buffer and resolve them to absolute paths.
---@description
--- Three sources, tried in order at the cursor: a Markdown link (built-in
--- pattern, or markdown.nvim's scanner when present — see `links_in_line`), a
--- `<figure>`/`<figcaption>` block (markdown.nvim only), then a bare
--- filesystem path with no link syntax at all (gopath.nvim, soft dependency —
--- see `resolve_via_gopath`), falling back to Vim's own `<cfile>` when none of
--- those apply. Every source funnels through the same `resolve_target`, so a
--- hit from any of them is indistinguishable to the rest of the plugin.

local M = {}

---@return ImagesNvim.Config
local function cfg()
  return require("images.config").get()
end

--- Whether a target looks like an image file (by extension alone).
---@param target string
---@return boolean
function M.is_image(target)
  local ext = target:match("%.([%w]+)%s*$") or target:match("%.([%w]+)[?#]")
  if not ext then return false end
  ext = ext:lower()
  -- A wrong-shaped `extensions` (e.g. `"png"`, a plausible typo for the list)
  -- would otherwise reach `ipairs` as-is and throw ("bad argument #1 to
  -- 'ipairs' (table expected, got string)", reproduced) on essentially every
  -- cursor-based resolve -- degrade to the default list instead (ERR-22).
  -- Mirrors `config.DEFAULTS.extensions`.
  local extensions = cfg().extensions
  if type(extensions) ~= "table" then extensions = { "png", "jpg", "jpeg", "gif", "webp", "bmp", "svg" } end
  for _, e in ipairs(extensions) do
    if e == ext then return true end
  end
  return false
end

---- How long a failed `soft_require` is believed before the module is looked for again, in
--- milliseconds: a plugin added to 'runtimepath' later is found after that.
M.SOFT_REQUIRE_RETRY_MS = 5000

---@type table<string, number>  module -> `uv.hrtime()` of the failed lookup
local missing = {}

--- `require(name)` for an optional dependency, or nil when it is not there. A failed `require` is
--- not cached by Lua: every call walks all of `package.loaders` and 'runtimepath' again, which cost
--- an orphan scan of a notes tree 20 s for one call per line. So a failure is remembered for
--- `SOFT_REQUIRE_RETRY_MS`; a module that is loaded or preloaded meanwhile counts at once.
---@param name string
---@return table|nil
function M.soft_require(name)
  local loaded = package.loaded[name]
  if type(loaded) == "table" then return loaded end
  local failed = missing[name]
  if failed and not package.preload[name] and (vim.uv.hrtime() - failed) / 1e6 < M.SOFT_REQUIRE_RETRY_MS then return nil end
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" then
    missing[name] = nil
    return mod
  end
  missing[name] = vim.uv.hrtime()
  return nil
end

--- Where the parentheses of a link that open at `open` end, and what they hold.
--- `<…>` may hold any parenthesis; elsewhere a pair belongs to the target
--- (`shot (1).png`). Without a balanced end the first `)` ends the link.
---@param line string
---@param open integer index of the `(`
---@return integer|nil close index of the `)`
---@return string inner
local function link_parens(line, open)
  local _, close = line:find("^%s*<[^<>]*>[^)]*%)", open + 1)
  if not close then
    _, close = line:find("^%b()", open)
  end
  close = close or line:find(")", open + 1, true)
  return close, close and line:sub(open + 1, close - 1) or ""
end

--- The destination out of what a link's parentheses hold: `<…>` loses its
--- brackets, and a title (`"…"`, `'…'`, `(…)`) behind the target is not part of
--- it. A space inside the target survives (`my image.png`, `shot (1).png`).
---@param inner string
---@return string
function M.link_destination(inner)
  local text = vim.trim(inner)
  local angled = text:match("^<([^<>]*)>")
  if angled then return angled end
  return text:match('^(.-)%s+"[^"]*"$') or text:match("^(.-)%s+'[^']*'$") or text:match("^(%S+%.%w+)%s+%([^()]*%)$") or text
end

--- Every link target on a line, with its column range (1-based, both bounds
--- inclusive).
---
--- Prefers markdown.nvim's scanner, which understands raw HTML alongside
--- `![alt](target)` — `<img src="…">` inside a `<figure>` block is exactly the
--- pattern that gives a caption in Markdown, and without this delegation every
--- captioned image would be invisible to `:Image`. Without markdown.nvim the
--- built-in Markdown pattern stands.
---@param line string
---@param lnum integer|nil only relevant for passing on to markdown.nvim
---@return { target: string, from: integer, to: integer }[]
function M.links_in_line(line, lnum)
  local scan = M.soft_require("markdown.core.link_scan")
  if scan and type(scan.from_line) == "function" then
    local out = {}
    for _, link in ipairs(scan.from_line(line, lnum or 1)) do
      out[#out + 1] = { target = link.target, from = link.col + 1, to = link.col_end + 1 }
    end
    return out
  end
  return M.markdown_links(line)
end

--- The Markdown links of a line, found without markdown.nvim (see `M.links_in_line`).
---@param line string
---@return { target: string, from: integer, to: integer }[]
function M.markdown_links(line)
  local out = {}
  local init = 1
  while true do
    local s, open = line:find("](", init, true)
    if not s then break end
    local e, inner = link_parens(line, open)
    if not e then
      init = open + 1
    else
      -- Start of the link including `![alt` or `[text`, so that the cursor may
      -- sit anywhere in the link rather than only inside the parentheses.
      local from = line:sub(1, s):find("!?%[[^%[]*$") or s
      local target = M.link_destination(inner)
      if target ~= "" then out[#out + 1] = { target = target, from = from, to = e } end
      init = e + 1
    end
  end
  return out
end

--- Normalise a path: consistently `/` rather than a mix of `/` and `\`.
---
--- `fnamemodify(p, ":p")` does not normalise consistently on Windows — a path
--- assembled with `/` came back in testing as `C:\...\0/assets\a.png`, slash
--- and backslash mixed within the same string. For `io.open`/`nvim_ui_send`
--- that is immaterial, Windows accepts both; as a key in a string set (see
--- `images.orphans`, which deduplicates compared paths exactly that way) it
--- turns two genuinely identical files into two different strings.
---
--- `p` is the absolute path of something that is there: a `$NAME` in it is part
--- of the name, not a variable (`expand_env`), or an action would write to
--- another file than the one shown.
---@param p string
---@return string
local function normalize(p)
  return vim.fs.normalize(p, { expand_env = false })
end
M.normalize_path = normalize

--- One spelling per file, to ask whether two absolute paths name the same one: the folder is where it really is.
--- Neovim gives a buffer and the working directory that spelling, everybody else has the path as it was written
--- (`~/notes` as a link, `/tmp` on macOS). The name stays as it is, also that of a file that is not there or is a
--- link itself. Asks the disk: for a path that may be looked at.
---@param path string
---@return string
function M.real_folder(path)
  path = normalize(path)
  local dir, name = path:match("^(.*/)([^/]+)$")
  local real = dir and vim.uv.fs_realpath(dir)
  if not real then return path end
  real = normalize(real)
  return (real:sub(-1) == "/" and real or real .. "/") .. name
end

---@param path string
---@return boolean
local function is_absolute(path)
  return path:match("^[/\\]") ~= nil or path:match("^%a:[/\\]") ~= nil
end

--- One lookup of a link: which document it is in, and what may be looked at.
---@class Images.Lookup
---@field buf integer|nil buffer whose directory to resolve against
---@field typed boolean|nil a path from the user: looked at wherever it leads
---@field yes string|nil what the user agreed to (`images.share`)
---@field away string|nil the first path on another computer, not looked at

--- `uv.fs_stat` for a path a link leads to: one on another computer is noted in `look.away` instead.
---@param path string
---@param look Images.Lookup
---@return uv.fs_stat.result|nil
local function stat(path, look)
  if not look.typed and require("images.share").foreign(path, look.buf, look.yes) then
    look.away = look.away or path
    return nil
  end
  return vim.uv.fs_stat(path)
end

--- The file `path` names, as it is written (`$NAME` and `~` are not expanded).
---@param path string
---@param look Images.Lookup
---@return string|nil absolute path, if the file exists
local function file_at(path, look)
  if is_absolute(path) then return stat(path, look) and normalize(vim.fn.fnamemodify(path, ":p")) or nil end

  -- The document's directory before the working directory: a link means the
  -- file beside its document, also when the cwd holds one of the same name.
  local bases = {}
  local name = vim.api.nvim_buf_get_name(look.buf or 0)
  if name ~= "" then bases[#bases + 1] = vim.fn.fnamemodify(name, ":p:h") end
  bases[#bases + 1] = vim.uv.cwd()

  for _, base in ipairs(bases) do
    if base and base ~= "" then
      local candidate = base .. "/" .. path
      if vim.uv.fs_stat(candidate) then return normalize(vim.fn.fnamemodify(candidate, ":p")) end
    end
  end
  return nil
end

---@param target string link text, taken as a path
---@param look Images.Lookup
---@return string|nil absolute path, if the file exists
local function existing_path(target, look)
  -- A file really named `$NAME.png` comes before the one the variable leads to.
  local literal = target:find("[$%%~]") and file_at(target, look)
  if literal then return literal end

  -- Deliberately not `vim.fn.expand`. `target` is link text read out of a
  -- Markdown buffer, and a backtick span in vim.fn.expand's argument is a
  -- *command substitution* run through `&shell` -- so
  -- `![x](`mkdir /tmp/pwned; echo a.png#`)` executed on resolve. Confirmed:
  -- the directory appeared. The trailing `#` is what got it past is_image,
  -- whose second alternative matches an extension anywhere before a `?`/`#`.
  -- Only `~` and environment variables are wanted here, which is all
  -- expand_path does.
  local expanded = require("lib.nvim.cross.fs.expand_path")(target)

  -- An older markdown.nvim looks at whatever it is given: nothing on another computer goes there.
  local away = not look.typed and require("images.share").foreign(expanded, look.buf, look.yes)
  local ok, path_util = pcall(require, "markdown.util.path")
  if ok and not away and type(path_util.resolve) == "function" then
    local resolved = path_util.resolve(target, look.yes)
    if resolved and stat(resolved, look) then return normalize(resolved) end
  end
  return file_at(expanded, look)
end

--- What a link that starts with `/` means to a site generator (`/assets/a.png`
--- in Hugo and others), when there is no such file on this computer: a file
--- below the project, else below the document's folder or the working directory.
---@param target string link text, taken as a path
---@param buf integer|nil
---@return string|nil absolute path, if the file exists
local function below_project(target, buf)
  if not target:match("^/[^/]") then return nil end
  local bases = {}
  local name = vim.api.nvim_buf_get_name(buf or 0)
  if name ~= "" then
    local doc_dir = require("images.orphan_index").norm(vim.fn.fnamemodify(name, ":p:h"))
    bases = { require("images.orphans").project_root(doc_dir), doc_dir }
  end
  bases[#bases + 1] = vim.uv.cwd()
  for _, base in ipairs(bases) do
    if vim.uv.fs_stat(base .. target) then return normalize(base .. target) end
  end
  return nil
end

--- Resolve a relative path. Uses markdown.nvim's resolver when present — it
--- already knows several base directories and normalises Windows paths
--- correctly. Otherwise the buffer's directory, then cwd. An absolute path that
--- does not exist is looked for below the project (see `below_project`).
---@param target string
---@param buf integer|nil buffer whose directory to resolve against
---@param typed boolean|nil a path from the user, not a link: absolute means absolute
---@param yes string|nil what the user agreed to, see `images.share`
---@return string|nil absolute path, if the file exists
---@return string|nil away no path, because this one is on another computer and was not looked at
function M.to_path(target, buf, typed, yes)
  if target:match("^%a+://") then
    return nil -- not a path; who can show a remote picture asks `images.remote` first
  end
  ---@type Images.Lookup
  local look = { buf = buf, typed = typed, yes = yes }
  local path = existing_path(target, look)
  if not path and not typed then path = below_project(target, buf) end
  if path then return path end
  if not target:find("%%%x%x") then return nil, look.away end
  -- `my%20image.png`: the spelling Markdown wants for a name with a space, and
  -- the one other editors write. The literal name came first: `50%25.png` can
  -- be a file as well.
  local decoded = target:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  if decoded:find("[%z\1-\31]") then return nil, look.away end
  path = existing_path(decoded, look)
  if not path and not typed then path = below_project(decoded, buf) end
  if path then return path end
  return nil, look.away
end

--- A picture that is on another computer and was not looked at.
---@class Images.Away
---@field raw string the link
---@field path string where it leads
---@field buf integer the document
---@field win integer

--- For a command on the picture under the cursor that found it on another computer: ask, and call `go` with its path
--- after a yes. `go` hands it on as a path of the user's, so nobody asks again.
---@param away Images.Away
---@param go fun(path: string)
---@return boolean asked false when nobody can be asked
function M.ask(away, go)
  return require("images.share").ask(away.path, function(yes)
    local path
    if vim.api.nvim_buf_is_valid(away.buf) then path = M.to_path(away.raw, away.buf, nil, yes) end
    if not path then
      require("lib.nvim.notify").create("[images]").warn("image not found: " .. require("images.remote").scrub(away.raw))
      return
    end
    -- the picture belongs below its link
    if vim.api.nvim_win_is_valid(away.win) and vim.api.nvim_win_get_buf(away.win) == away.buf then
      vim.api.nvim_set_current_win(away.win)
    end
    go(path)
  end)
end

--- Resolve a raw target (link text or `<cfile>`) into a `Target`.
---
--- A remote URL is NOT downloaded here — `path` is then simply the URL itself.
--- The download happens later, where somebody asked to see exactly this
--- picture (see `images.remote`'s module docs: resolving must never trigger
--- network requests unasked).
---@param raw string
---@param lnum integer
---@return ImagesNvim.Target|nil
---@return string|nil err
---@return Images.Away|nil away
local function resolve_target(raw, lnum)
  local remote = require("images.remote")
  if not M.is_image(raw) then return nil, "not an image target: " .. remote.scrub(raw) end
  if remote.is_remote(raw) then return { raw = raw, path = raw, lnum = lnum } end
  local path, away = M.to_path(raw)
  if away then
    local where = { raw = raw, path = away, buf = vim.api.nvim_get_current_buf(), win = vim.api.nvim_get_current_win() }
    return nil, "on another computer, not looked at: " .. remote.scrub(raw), where
  end
  if not path then return nil, "image not found: " .. remote.scrub(raw) end
  return { raw = raw, path = path, lnum = lnum }
end

--- A plain filesystem path under the cursor, outside any Markdown link --
--- `docs/assets/wezterm_padding.png` written as bare text, not
--- `![alt](...)`.
---
--- Soft dependency on gopath.nvim (`display.gopath_fallback`, default true):
--- its resolver pipeline already solves "what path is the cursor on" far more
--- robustly than Vim's own `<cfile>` below it -- several base directories, an
--- existence check, a whole-line fallback -- and reimplementing any part of
--- that here would be exactly the duplication this integration exists to
--- avoid. Absent gopath.nvim, or with the option off, this returns nil and
--- `<cfile>` remains the fallback it always was.
---
--- Only a CONFIRMED existing path is accepted (`res.exists`): gopath itself
--- offers to create a missing file when the user deliberately opens one, but
--- a hover glancing past a typo has no business popping up a "create this
--- file?" prompt. `M.is_image` is what keeps this from ever hijacking a
--- hover onto something gopath resolved for an unrelated reason (an LSP
--- symbol, a `:help` subject, a URL) -- none of those end in a configured
--- image extension, so they fall straight through.
---@param lnum integer
---@return ImagesNvim.Target|nil
local function resolve_via_gopath(lnum)
  if cfg().display.gopath_fallback == false then return nil end

  local ok, gopath = pcall(require, "gopath.resolve")
  if not ok then return nil end

  local ok_res, res = pcall(gopath.resolve_at_cursor)
  if not ok_res or not res then return nil end
  if not (res.exists and type(res.path) == "string" and M.is_image(res.path)) then return nil end

  return { raw = res.path, path = normalize(res.path), lnum = lnum }
end

--- Whether a word of the line is a path on another computer. gopath.nvim looks at what it finds, so it is not asked then.
---@param line string
---@return boolean
local function names_another_computer(line)
  local share = require("images.share")
  if not share.is_windows() then return false end
  local expand_path, decode = require("lib.nvim.cross.fs.expand_path"), require("lib.nvim.uri").decode
  -- the quotes and brackets a path may stand in
  for word in line:gmatch("[^%s\"'`<>()%[%]|,;=]+") do
    for _, spelled in ipairs({ word, expand_path(word), decode(word) }) do
      if share.foreign(spelled) then return true end
    end
  end
  return false
end

--- Image target under the cursor: the line's Markdown links first, then a
--- `<figure>` block, then a plain path via gopath.nvim, otherwise `<cfile>`.
---@return ImagesNvim.Target|nil
---@return string|nil err
---@return Images.Away|nil away for `M.ask`
function M.under_cursor()
  local pos = vim.api.nvim_win_get_cursor(0)
  local lnum, col = pos[1], pos[2] + 1
  local line = vim.api.nvim_get_current_line()

  -- A buffer showing an opened image file (`display.show_on_open`) means that file, wherever the cursor is.
  local shown = require("images.buffer_view").file_of(0)
  if shown then return resolve_target(shown, lnum) end

  for _, link in ipairs(M.links_in_line(line, lnum)) do
    if col >= link.from and col <= link.to then return resolve_target(link.target, lnum) end
  end

  -- Cursor inside a `<figure>` block but not on the `<img>` itself (typically
  -- on the `<figcaption>` line): markdown.nvim resolves the block as a whole,
  -- so the caption refers to the same image as the tag above it.
  local ok_html, html = pcall(require, "markdown.core.html_links")
  if ok_html and type(html.figure_at) == "function" then
    local fig = html.figure_at(vim.api.nvim_get_current_buf(), lnum)
    if fig then return resolve_target(fig.target, lnum) end
  end

  local gopath_target = not names_another_computer(line) and resolve_via_gopath(lnum)
  if gopath_target then return gopath_target end

  local cfile = vim.fn.expand("<cfile>")
  if cfile == "" then return nil, "no link or file name under the cursor" end
  return resolve_target(cfile, lnum)
end

--- A first part that is `~`, `$NAME`, `${NAME}` or `%NAME%` and nothing else, as the commands of lib.nvim see it.
local REFERENCES = { "^~$", "^%$[%w_]+$", "^%${[%w_]+}$", "^%%[%w_]+%%$" }

---@param path string
---@return boolean
local function starts_with_reference(path)
  local first = path:match("^[^/\\]*")
  return vim.iter(REFERENCES):any(function(pattern)
    return first:find(pattern) ~= nil
  end)
end

--- Resolve a path the user typed (`:Image replace assets/a.png`): relative to
--- the working directory, as every command reads it and as `<Tab>` completed it.
--- Only what is not there is read like a link (`M.to_path`, the document's
--- directory first).
---
--- A file that exists as written comes first, also one called `$NAME.png`; else
--- `~` and `$NAME` are expanded, once. Only a `~` or a variable that is the whole
--- first part (`$NAME/a.png`) is expanded in any case, as the commands do it.
---@param path string
---@return string|nil absolute path, if the file exists
function M.typed_path(path)
  if not path:match("^%a+://") then
    if not starts_with_reference(path) and vim.uv.fs_stat(path) then
      return normalize(is_absolute(path) and vim.fn.fnamemodify(path, ":p") or vim.uv.cwd() .. "/" .. path)
    end
    local expanded = require("lib.nvim.cross.fs.expand_path")(path)
    if vim.uv.fs_stat(expanded) then return normalize(vim.fn.fnamemodify(expanded, ":p")) end
  end
  return M.to_path(path, nil, true)
end

--- The picture meant by `path`, or by the cursor when it is `nil`: a file, or
--- the address of a remote picture as it is. For a caller that can show both.
---@param path string|nil
---@return string|nil file_or_url
---@return integer|nil lnum the line of the link under the cursor
---@return string|nil why set for a picture on another computer only
---@return Images.Away|nil away for `M.ask`
function M.picture(path)
  if path then
    if require("images.remote").is_remote(path) then return path end
    return M.typed_path(path)
  end
  local target, why, away = M.under_cursor()
  if not target then return nil, nil, away and why, away end
  return target.path, target.lnum
end

--- Resolve `path`, or the image under the cursor when it is `nil` — the same
--- pattern `:Image replace`, `:Image redact` and `:Image export` all need
--- ("explicit path or cursor target"), in one place rather than duplicated
--- three times.
---
--- Always a file of the user's own. A remote picture is refused with a
--- sentence for the user, also when a copy of it lies in the cache: what reads,
--- changes or writes beside "the original" must never take that copy for it.
---@param path string|nil
---@return string|nil absolute path
---@return string|nil err set for a remote picture, and for one on another computer
---@return Images.Away|nil away for `M.ask`
function M.path_or_cursor(path)
  local picture, _, why, away = M.picture(path)
  if away then return nil, why, away end
  local remote = require("images.remote")
  if picture and remote.is_remote(picture) then
    return nil, ("this needs a file on disk, save the picture from the net first: %s"):format(remote.label(picture))
  end
  return picture
end

return M
