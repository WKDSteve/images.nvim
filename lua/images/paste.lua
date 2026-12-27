---@module 'images.paste'
---@brief Save the clipboard image to a file and insert the link.
---@description
--- The everyday case for documentation: take a screenshot, `:Image paste`,
--- done. The image lands as a PNG next to the document (or in the configured
--- subdirectory) and the markdown link is inserted at the cursor.
---
--- With `paste.ask_alt_text = true`, `M.run` asks for alt text before inserting
--- (through ui.nvim's UI kit when present). Default `false`, so the fast case
--- — screenshot, one keypress, done — is not interrupted by a prompt most
--- invocations do not need.
---
--- Platforms:
--- * Windows — `powershell.exe -STA` with `System.Windows.Forms.Clipboard`.
---   The `-STA` is mandatory: the clipboard API requires a single-threaded
---   apartment thread, otherwise it always returns `null`. Deliberately
---   `powershell.exe` (5.1) rather than `pwsh`, because PowerShell 7 has no
---   `-STA` and WinForms is not reliably available there.
--- * Linux — `wl-paste` (Wayland), otherwise `xclip` (X11).
--- * macOS — `pngpaste`, if installed.

local M = {}

---@return ImagesNvim.Config
local function cfg()
  return require("images.config").get()
end

---@return Lib.Notify.Notifier
local function notify()
  return require("lib.nvim.notify").create("[images]")
end

--- ui.nvim's optional UI kit. Without it callers fall back to Neovim's own
--- primitives — the kit is a convenience, not a prerequisite.
---@return table|nil
local function kit()
  local ok, k = pcall(require, "ui.kit")
  return ok and k or nil
end

--- lib.nvim's minimal coroutine async/await runner -- used by
--- `paste_with_name`, a genuinely linear pipeline (capture -> target path ->
--- move -> optional alt text -> insert link). Not used by
--- `images.win_clipboard_worker`, which is a persistent process reacting to
--- several independent, sometimes-racing event sources and stays callback-
--- based for that reason -- see that module's own header.
---@return table
local function async_mod()
  return require("lib.nvim.async")
end

--- Check `out` after a write: does it exist, and is it non-empty? An empty
--- or missing file (nothing was on the clipboard) is reported the same way
--- regardless of which platform branch produced it.
---@param out string
---@param callback fun(ok: boolean, err: string|nil)
---@return nil
local function finish_from_file(out, callback)
  local stat = vim.uv.fs_stat(out)
  if not stat or stat.size == 0 then
    pcall(vim.uv.fs_unlink, out)
    callback(false, "no image in the clipboard")
    return
  end
  callback(true)
end

--- Write the clipboard image to `out`. Asynchronous like `images.screenshot`'s
--- `capture`, so both follow the same call contract and
--- `capture_with_optional_name` need not distinguish sync from async.
---@param out string target path (PNG)
---@param callback fun(ok: boolean, err: string|nil)
---@return nil
local function clipboard_to_file(out, callback)
  local proc = require("images.proc")
  local is_windows = require("lib.nvim.cross.platform.is_windows")()

  -- Windows normally goes through a persistent worker, not a fresh
  -- `powershell.exe` per call -- see images.win_clipboard_worker for why: a
  -- cold `-STA` PowerShell with WinForms/Drawing loaded routinely takes a
  -- second or more (far worse under antivirus/EDR), and a fresh process pays
  -- that on every single paste. `paste.windows_persistent_helper = false`
  -- opts back out of keeping that process alive for the session -- every
  -- paste then falls through to the one-shot command below instead, exactly
  -- as before this module existed. Not unlinking `out` on failure here: the
  -- worker never touches `out` when it reports failure (see its own
  -- protocol -- `$img.Save` only runs on the success path), so there is
  -- nothing of ours to clean up. `out` is always a tempname by the time it
  -- reaches this function -- `M.replace` no longer hands this its final
  -- target directly either (see its own docstring); callers unlink it
  -- themselves on failure, which is the right owner for that decision, not
  -- this function guessing at what `out` means to whoever called it.
  if is_windows and cfg().paste.windows_persistent_helper ~= false then
    require("images.win_clipboard_worker").save_to_file(out, function(ok, err)
      if not ok then
        callback(false, err)
        return
      end
      finish_from_file(out, callback)
    end)
    return
  end

  local cmd ---@type string[]
  -- `wl-paste`/`xclip` write the image to stdout, and this callback writes
  -- those bytes to `out` itself, rather than a shell `>` redirect. `out` is
  -- not always a tempname -- `M.replace` hands it a path resolved from a
  -- Markdown link or the cursor (see `images.resolve.to_path`), which can
  -- legitimately contain a single quote ("John's screenshot.png") or, from a
  -- crafted link, worse. Interpolating that into a `sh -c "... > '%s'"`
  -- string (as this used to) is exactly the shell-injection shape
  -- `images.resolve.to_path`'s own module docs warn about for backtick
  -- command substitution -- an argv array to `wl-paste`/`xclip` plus a
  -- direct file write sidesteps it entirely, no escaping needed.
  local write_stdout = false
  local executable = require("lib.nvim.cross.executable")

  if is_windows then
    -- `paste.windows_persistent_helper = false`: the one-shot command this
    -- module used before the persistent worker existed, unchanged.
    local ps = table.concat({
      "Add-Type -AssemblyName System.Windows.Forms,System.Drawing;",
      "$img = [System.Windows.Forms.Clipboard]::GetImage();",
      "if ($img -eq $null) { exit 3 };",
      ("$img.Save(%s, [System.Drawing.Imaging.ImageFormat]::Png);"):format(require("images.ps_path").expr(out)),
    }, " ")
    cmd = { "powershell.exe", "-NoProfile", "-NonInteractive", "-STA", "-Command", ps }
  elseif require("lib.nvim.cross.platform.is_macos")() then
    if not executable.exists("pngpaste") then
      callback(false, "`pngpaste` not found (brew install pngpaste)")
      return
    end
    cmd = { "pngpaste", out }
  else
    if executable.exists("wl-paste") then
      cmd = { "wl-paste", "--type", "image/png" }
    elseif executable.exists("xclip") then
      cmd = { "xclip", "-selection", "clipboard", "-t", "image/png", "-o" }
    else
      callback(false, "neither `wl-paste` nor `xclip` found")
      return
    end
    write_stdout = true
  end

  -- `text = false` for the stdout-writing branch: `text = true` normalises
  -- `\r\n` to `\n` in the captured output, which would silently corrupt PNG
  -- bytes containing that sequence. The other branch never reads
  -- `result.stdout`, only `result.stderr` for an error message, where the
  -- normalisation is harmless.
  vim.system(require("images.start_argv")(cmd), { text = not write_stdout }, function(result)
    proc.settle(result) -- killed by a signal: a failure
    vim.schedule(function()
      if result.code == 3 then
        callback(false, "no image in the clipboard")
        return
      end
      if result.code ~= 0 then
        callback(false, ("could not read the clipboard (exit %d): %s"):format(result.code, vim.trim(result.stderr or "")))
        return
      end

      if write_stdout then
        if not result.stdout or #result.stdout == 0 then
          callback(false, "no image in the clipboard")
          return
        end
        local fd = io.open(out, "wb")
        if not fd then
          callback(false, "could not write file: " .. out)
          return
        end
        -- A full disk shows up here and nowhere else: `M.replace` would move the
        -- half file over the picture it replaces.
        local written, write_err = fd:write(result.stdout)
        local closed, close_err = fd:close()
        if not (written and closed) then
          pcall(vim.uv.fs_unlink, out)
          callback(false, ("could not write file: %s (%s)"):format(out, tostring(write_err or close_err)))
          return
        end
      end

      finish_from_file(out, callback)
    end)
  end)
end
-- Exposed for tests: the platform/config branching itself has no UI and no
-- real clipboard in it -- `lib.nvim.cross.platform.is_windows`,
-- `images.win_clipboard_worker` and `vim.system` are stubbed at the seam
-- instead (see TESTS/paste_target_spec.lua).
M.clipboard_to_file = clipboard_to_file

--- The suggested file name from the template — the prefill for the name prompt
--- and the fallback when no input of the user's own arrives.
---@param buf integer
---@return string|nil suggestion nil when the buffer has no file name
local function default_filename(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return nil end
  local doc_stem = vim.fn.fnamemodify(name, ":t:r")
  return cfg().paste.name_template:format(doc_stem, os.time())
end

--- What may be replaced by `.png` at the end of a typed name. Anything else behind a dot belongs to the name:
--- `api.v2` is not `api`, whose picture it would overwrite.
local REPLACED_EXTENSIONS = {}
for ext in ("png apng jpg jpeg jpe jfif gif webp bmp svg tif tiff avif heic heif ico pdf gz"):gmatch("%S+") do
  REPLACED_EXTENSIONS[ext] = true
end

--- Turn user input into a safe file name.
---
--- Only the file name itself counts: any path component entered (directories,
--- `..`) is discarded via `:t` rather than honoured — otherwise input like
--- `../../x` could write outside `paste.dir`. The extension is always forced to
--- `.png`, because `clipboard_to_file` writes PNG bytes regardless of the name;
--- any other extension would merely be mislabelled.
---@param input string raw user input
---@return string|nil the cleaned file name with `.png`, or nil when nothing usable remains
local function sanitize_filename(input)
  -- `fnamemodify(":t")` treats `\` as a path separator on Windows only -- on
  -- Linux/macOS a backslash is a valid file name character, so an entered
  -- "C:\Windows\name" would survive intact there. Normalising to `/` manually
  -- first makes the split platform-independent.
  local normalized = vim.trim(input or ""):gsub("\\", "/")
  local base = vim.fn.fnamemodify(normalized, ":t")
  -- Only a known extension is one: the end of "Kapitel 1.2" or of "api.v2" belongs to the name.
  local before, ext = base:match("^(.+)%.(%w+)$")
  local stem = vim.trim(ext and REPLACED_EXTENSIONS[ext:lower()] and before or base:match("^(.+)%.$") or base)
  if stem == "" or stem == "." or stem == ".." then return nil end
  return stem .. ".png"
end
-- Exposed for tests: a pure function, no terminal or filesystem needed.
M.sanitize_filename = sanitize_filename

--- Find an existing resource directory in the document's directory (e.g.
--- "Resources"/"Ressourcen", see `paste.existing_dir_names`) — when one exists
--- it is used instead of `paste.dir`, so that a second storage folder
--- ("assets") does not appear alongside one already being maintained.
--- Case-insensitive matching: Windows filesystems are case-insensitive anyway,
--- and an exact `"resources"` would otherwise miss an existing `Resources`.
---@param doc_dir string
---@return string|nil name of the directory found, as it appears on disk
local function find_existing_resource_dir(doc_dir)
  local candidates = cfg().paste.existing_dir_names
  if not candidates or #candidates == 0 then return nil end

  local wanted = {}
  for _, n in ipairs(candidates) do
    wanted[n:lower()] = true
  end

  local entries = vim.fn.readdir(doc_dir) or {}
  for _, entry in ipairs(entries) do
    if wanted[entry:lower()] and vim.fn.isdirectory(doc_dir .. "/" .. entry) == 1 then return entry end
  end
  return nil
end
-- Exposed for tests: reads only, never writes.
M.find_existing_resource_dir = find_existing_resource_dir

--- Words `:Image paste` accepts as a link-path mode, in place of `path=...`.
--- `rel`/`abs` are the short spellings of `relative`/`absolute`.
M.MODE_ALIASES = { rel = "relative", abs = "absolute" }
M.MODE_WORDS = { env = true, repos = true, rel = true, abs = true, relative = true, absolute = true }

--- `abs` spelled with an environment variable, or nil when it lies under no
--- known root. Roots come from the named-roots registry of lib.nvim
--- (`lib.nvim.fs.roots`: `$REPOS_DIR`, `$NVIM_CONFIG_DIR`, the user's own and
--- the ones other plugins registered, deepest wins); `paste.env_roots` is this
--- plugin's own addition and goes in per call (`extra`), never into the
--- registry's `setup`. Order: the roots the user named (`paste.env_roots` and
--- the registry's non-environment roots, so no variable can shadow them), then
--- gopath.nvim's `shorten_path` -- which also recognises a repos root by folder
--- name across machines -- then the full registry for a setup without gopath.
---@param abs string
---@return string|nil
function M.env_link_path(abs)
  local roots = require("lib.nvim.fs.roots")
  -- `force`: the user asked for the env spelling by choosing this mode, so
  -- the registry's global `enable` switch does not apply.
  local opts = { extra = cfg().paste.env_roots or {}, force = true }

  local explicit, explicit_name = roots.fold(abs, { extra = opts.extra, vars = {}, nvim_config = false, force = true })
  if explicit_name then return explicit end

  local ok, gopath = pcall(require, "gopath.env_shorten")
  if ok and type(gopath.shorten_path) == "function" then
    local shortened = gopath.shorten_path(abs)
    if shortened then return shortened end
  end

  local folded, name = roots.fold(abs, opts)
  if name then return folded end
  return nil
end

--- Turn the doc-relative link path `doc_rel` into whatever `mode` asks for.
--- Only the STRING inserted into the markdown link changes here — the file
--- itself always lands next to the document (or in `paste.dir`/an existing
--- resource folder, see `target_paths`), exactly as before this existed;
--- `mode` only picks how that location is spelled out in the link text.
---@param abs string absolute path of the image file on disk
---@param doc_rel string path relative to the document's own directory — what "relative" (the only behaviour before this existed) produces
---@param mode string|nil "relative" (default/nil) | "absolute" | "repos" | "env" | a literal custom prefix; "rel"/"abs" are accepted spellings of the first two
---@return string|nil link_path
---@return string|nil err
local function resolve_link_path(abs, doc_rel, mode)
  mode = M.MODE_ALIASES[mode or ""] or mode
  if not mode or mode == "" or mode == "relative" then return doc_rel, nil end

  if mode == "env" then
    -- Rooted at an environment variable when the file sits under a known
    -- root, else the doc-relative path: the same "outside the root" fallback
    -- as "repos" below, and never an error -- a document outside every known
    -- root is an ordinary case, not a misconfiguration.
    return M.env_link_path(abs) or doc_rel, nil
  end

  local forward_abs = (abs:gsub("\\", "/"))
  if mode == "absolute" then return forward_abs, nil end

  if mode == "repos" then
    local repos_dir = vim.env.REPOS_DIR
    if not repos_dir or repos_dir == "" then return nil, "$REPOS_DIR is not set" end
    local norm_repos = (repos_dir:gsub("\\", "/"))
    -- `$REPOS_DIR` may lead over a link: a document has the name of the real folder
    local real = vim.uv.fs_realpath(repos_dir)
    for _, top in ipairs({ norm_repos, real and (real:gsub("\\", "/")) or nil }) do
      if forward_abs:sub(1, #top + 1) == top .. "/" then return forward_abs:sub(#top + 2), nil end
    end
    -- Outside $REPOS_DIR: fall back to the same doc-relative path "relative"
    -- would produce, rather than erroring — mirrors buffer-ctx.nvim's
    -- ops/filepath.lua (mode="repos"), which falls back to the cwd-relative
    -- path for this same "outside the root" case, reserving the hard error
    -- for the variable being unset outright.
    return doc_rel, nil
  end

  -- Anything else is a literal custom prefix, joined onto the doc-relative
  -- path — e.g. mode="/static/img" -> "/static/img/assets/shot-1.png".
  return (mode:gsub("/+$", "")) .. "/" .. doc_rel, nil
end
-- Exposed for tests: writes nothing and needs no terminal.
M.resolve_link_path = resolve_link_path

--- Whether every `open` in `text` has its `close` behind it, and the other way round.
---@param text string
---@param open string one of `(`, `[`
---@param close string
---@return boolean
local function balanced(text, open, close)
  local depth = 0
  for char in text:gmatch(".") do
    if char == open then
      depth = depth + 1
    elseif char == close then
      depth = depth - 1
      if depth < 0 then return false end
    end
  end
  return depth == 0
end

--- A path as the target of a link: a space ends the target in Markdown, `#` and `?` cut it off in a URL and a
--- parenthesis without its other half ends the link, so these are written `%XX`, which `images.resolve.to_path`
--- reads back. A path without any stays as it is, `my%20shot.png` included: that is the name of the file, and
--- names are tried as they stand first. Where something is encoded every `%` of the name itself is as well, or
--- reading the link would decode what belongs to the name.
---@param path string a path as it is on disk
---@return string
local function encode_link(path)
  local parens = not balanced(path, "(", ")")
  if not parens and not path:find("[ #?]") then return path end
  local encoded = path:gsub("%%", "%%25"):gsub(" ", "%%20"):gsub("#", "%%23"):gsub("%?", "%%3F")
  if parens then encoded = encoded:gsub("%(", "%%28"):gsub("%)", "%%29") end
  return encoded
end
M.encode_link = encode_link

--- Whether `%s` in a link template is a URL: the target of a Markdown link or an HTML attribute. Not in
--- `![[%s]]` or `\includegraphics{%s}`, where `%20` would be part of the name.
---@param template string
---@return boolean
local function takes_url(template)
  return template:find("%]%([^%)]*%%s") ~= nil or template:find("=%%s") ~= nil or template:find("=[\"'][^\"'>]*%%s") ~= nil
end

--- `file`, or `file` with `-2`, `-3`, … behind its stem when `dir` already holds one of that name: the
--- template's time counts whole seconds, so a second paste within one would overwrite the first. Only for
--- names from the template: a name the user gave means that file.
---@param dir string
---@param file string
---@return string
local function free_name(dir, file)
  local stem, ext = file:match("^(.+)(%.[^.]*)$")
  if not stem then
    stem, ext = file, ""
  end
  local candidate, n = file, 1
  while vim.uv.fs_lstat(dir .. "/" .. candidate) do
    n = n + 1
    candidate = ("%s-%d%s"):format(stem, n, ext)
  end
  return candidate
end

--- Determine the target path for a new image. Creates nothing: the directory
--- is made by `ensure_dir`, and only AFTER a successful capture (see
--- `paste_with_name`) — otherwise an empty clipboard, for instance, would
--- still create an `assets` directory with nothing written into it.
---@param buf integer
---@param filename_override string|nil an already sanitised name; nil = template
---@param path_mode string|nil see `resolve_link_path`; nil = "relative"
---@return string|nil absolute path
---@return string|nil link path to use in the markdown link
---@return string|nil err
---@return string|nil dir the directory `abs` goes into (may not exist yet)
---@return string|nil url the link path with its spaces encoded, see `encode_link`
local function target_paths(buf, filename_override, path_mode)
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" then return nil, nil, "the buffer has no file name — save it first" end

  local c = cfg().paste
  local doc_dir = vim.fn.fnamemodify(name, ":p:h")
  local doc_stem = vim.fn.fnamemodify(name, ":t:r")

  local sub = find_existing_resource_dir(doc_dir) or c.dir or ""
  local dir = (sub ~= "") and (doc_dir .. "/" .. sub) or doc_dir

  local file = filename_override or free_name(dir, c.name_template:format(doc_stem, os.time()))
  local abs = dir .. "/" .. file
  local doc_rel = (sub ~= "") and (sub .. "/" .. file) or file

  local link_path, mode_err = resolve_link_path(abs, doc_rel, path_mode)
  if not link_path then return nil, nil, mode_err end
  local url = encode_link(link_path)
  if path_mode and path_mode ~= "" and not M.MODE_WORDS[path_mode] then
    -- a prefix the user wrote is part of a URL already (`/my%20site`): only its spaces are left to encode
    url = link_path:sub(1, #link_path - #doc_rel):gsub(" ", "%%20") .. encode_link(doc_rel)
  end
  return abs, link_path, nil, dir, url
end

--- lib.nvim's "this path does not exist" dialog (the module behind ui.nvim's
--- `ui.kit.create_on_missing`), or nil on a lib.nvim that predates it.
--- Required from lib.nvim, not through `ui.kit`: lib.nvim is a hard dependency,
--- ui.nvim is not (see `kit()`).
---@return Lib.UI.Kit.CreateOnMissingModule|nil
local function create_on_missing_mod()
  local ok, mod = pcall(require, "lib.nvim.ui.kit.create_on_missing")
  return ok and type(mod) == "table" and type(mod.open) == "function" and mod or nil
end

--- Make sure the target directory exists. Awaited inside `paste_with_name`'s
--- coroutine. A directory with more than one missing level is offered through
--- `kit.create_on_missing` (Create / Open in filetree / Cancel) unless
--- `paste.confirm_create_dir` is `false`, or the dialog is not available — then
--- it is created silently, as before the question existed. A single missing level
--- (`assets/` next to the document) is always created silently.
---@param dir string
---@return boolean ok true: the directory exists now
---@return string|nil why on false: "cancelled" | "filetree" | "error" | an error message
local function ensure_dir(dir)
  if vim.fn.isdirectory(dir) == 1 then return true end

  -- Only a deeper gap is worth a question: one missing level (the usual `assets/` next to the
  -- document) is created without one. `missing` counts the levels that do not exist yet.
  local missing, probe = 0, dir
  while probe ~= "" and vim.fn.isdirectory(probe) == 0 do
    missing = missing + 1
    local parent = vim.fn.fnamemodify(probe, ":h")
    if parent == probe then break end
    probe = parent
  end

  local com = missing > 1 and cfg().paste.confirm_create_dir ~= false and create_on_missing_mod() or nil
  if not com then
    local ok = pcall(vim.fn.mkdir, dir, "p")
    if not ok or vim.fn.isdirectory(dir) == 0 then return false, "could not create the directory: " .. dir end
    return true
  end

  local res = async_mod().await(function(resume)
    -- A trailing "/" asks for a directory; `open = false`: nothing is opened,
    -- the paste goes on with the new directory.
    com.open({ path = dir .. "/", open = false, on_done = resume })
  end)
  if res and (res.action == "created" or res.action == "exists") then return true end
  return false, res and res.action or "cancelled"
end

--- Move `src` to `dst`, replacing what is there: see `images.file_replace` for what a plain rename gets
--- wrong. `M.replace` is the caller this matters for — `dst` there is a real, pre-existing file worth
--- protecting, not a fresh tempname.
---@param src string
---@param dst string
---@return boolean ok
---@return string|nil err
local function move_file(src, dst)
  return require("images.file_replace").move(src, dst)
end
-- Exposed for tests: `vim.uv.fs_rename` is stubbed to force the EXDEV
-- fallback (no real second drive needed) -- see TESTS/paste_target_spec.lua.
M.move_file = move_file

--- Put the cursor where the link still needs typing -- its empty alt text, or
--- the path of one that already has alt text -- and enter insert mode, instead
--- of leaving it behind the link where nothing is left to write
--- (`lib.nvim.markdown.link_cursor`, tuned by `paste.link_cursor`). Falls back
--- to the old behaviour (cursor behind the link) without that module.
---@param win integer
---@param buf integer the buffer the link went into
---@param row integer 0-based row the link was inserted at
---@param col integer 0-based byte column the link starts at
---@param link string the inserted text
---@return nil
local function place_cursor(win, buf, row, col, link)
  -- The paste is asynchronous: if the window has since switched to another
  -- buffer, `row`/`col` mean nothing there, so the cursor is left alone.
  if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then return end
  -- `link_cursor` enters `win` and starts insert mode: not when the user is working elsewhere by now
  local here = vim.api.nvim_get_current_win() == win
  local ok, link_cursor = pcall(require, "lib.nvim.markdown.link_cursor")
  if here and ok and link_cursor.place(win, row, col, link, cfg().paste.link_cursor, buf) then return end
  pcall(vim.api.nvim_win_set_cursor, win, { row + 1, col + #link })
end

local SEL_NS = vim.api.nvim_create_namespace("images.paste.selection")

---@param buf integer
---@param range { srow: integer, scol: integer, erow: integer, ecol: integer }
---@return string|nil text nil when the range is not in the buffer
local function range_text(buf, range)
  local ok, lines = pcall(vim.api.nvim_buf_get_text, buf, range.srow, range.scol, range.erow, range.ecol, {})
  return ok and table.concat(lines, "\n") or nil
end

--- Follow the selection through edits made while the capture runs: a screenshot takes seconds, and the
--- positions it was selected at may hold other text by then.
---@param buf integer
---@param sel ImagesNvim.PasteSelection
---@return ImagesNvim.PasteSelection sel a copy that `tracked_selection` can find again
local function track_selection(buf, sel)
  local ok, mark = pcall(vim.api.nvim_buf_set_extmark, buf, SEL_NS, sel.srow, sel.scol, {
    end_row = sel.erow,
    end_col = sel.ecol,
    right_gravity = true,
    end_right_gravity = false,
  })
  return vim.tbl_extend("force", sel, { mark = ok and mark or nil, raw = range_text(buf, sel) })
end

--- Where a tracked selection is now, or nil when its text is no longer what was selected.
---@param buf integer
---@param sel ImagesNvim.PasteSelection
---@return ImagesNvim.PasteSelection|nil
local function tracked_selection(buf, sel)
  if not sel.mark then return sel end
  local pos = vim.api.nvim_buf_get_extmark_by_id(buf, SEL_NS, sel.mark, { details = true })
  pcall(vim.api.nvim_buf_del_extmark, buf, SEL_NS, sel.mark)
  if not pos[1] then return nil end
  local now = { srow = pos[1], scol = pos[2], erow = pos[3].end_row, ecol = pos[3].end_col, text = sel.text }
  return range_text(buf, now) == sel.raw and now or nil
end

---@class ImagesNvim.PasteTarget
---@field buf integer the document
---@field win integer the window it was shown in
---@field release fun(): integer[]|nil where the cursor of the start is by now (`lib.nvim.buffer.hold`)
---@field sel ImagesNvim.PasteSelection|nil the selection the link replaces, tracked

--- Where a paste goes: settled when it is asked for, before the first prompt. The prompts stay open while another
--- window is entered, and the capture takes its time.
---@param sel ImagesNvim.PasteSelection|nil
---@return ImagesNvim.PasteTarget
local function target_here(sel)
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local pos = vim.api.nvim_win_get_cursor(win)
  return {
    buf = buf,
    win = win,
    release = require("lib.nvim.buffer.hold")(buf, { pos[1] - 1, pos[2] }),
    sel = sel and track_selection(buf, sel),
  }
end

--- The paste ends without a link: nothing is watched any longer.
---@param target ImagesNvim.PasteTarget
---@return nil
local function drop(target)
  target.release()
  if target.sel and vim.api.nvim_buf_is_valid(target.buf) then tracked_selection(target.buf, target.sel) end
end

--- Insert the link where the paste was asked for. Runs after the clipboard write — synchronously right afterwards, or
--- asynchronously after the alt-text prompt — and therefore rechecks the buffer: it may have been closed or set
--- `nomodifiable` in the meantime. Its window may have been closed too or show another buffer: the link goes into the
--- document all the same. Either way the image is written regardless — only the link is missing, and the user should
--- hear about it.
---@param target ImagesNvim.PasteTarget
---@param rel string path as it goes into the link (relative, absolute, or env-rooted -- see `resolve_link_path`)
---@param alt string|nil alt text; empty or nil = no alt text
---@param url string|nil `rel` with its spaces encoded, for a template that takes a URL
---@return nil
local function insert_link(target, rel, alt, url)
  local buf, win, sel = target.buf, target.win, target.sel
  local at = target.release()
  if not vim.api.nvim_buf_is_valid(buf) then
    notify().warn("the buffer is gone — the image is at " .. rel)
    return
  end
  if not vim.bo[buf].modifiable then
    notify().warn("the buffer is not modifiable — the image is at " .. rel)
    return
  end

  -- Avoid backslashes in the link: markdown paths travel better with `/`.
  local c = cfg().paste
  local has_alt = alt and alt ~= ""
  local template = has_alt and c.alt_link_template or c.link_template
  local forward = ((takes_url(template) and url or rel):gsub("\\", "/"))
  -- a `]` without its `[` would end the alt text early and take the path with it; a selection comes escaped
  -- a bracket typed with its backslash is already literal: it neither counts nor gets a second one
  if has_alt and not sel and template:find("[%s]", 1, true) and not balanced((alt:gsub("\\.", "")), "[", "]") then
    alt = alt:gsub("\\?.", function(part)
      if part == "[" or part == "]" then return "\\" .. part end
    end)
  end
  local link = has_alt and template:format(alt, forward) or template:format(forward)

  local pos
  if sel then
    sel = tracked_selection(buf, sel)
    if not sel then
      notify().warn("the selected text has changed — the image is at " .. rel)
      return
    end
    pos = { sel.srow + 1, sel.scol }
  elseif at then
    pos = { at[1] + 1, at[2] }
  else
    notify().warn("the line the link was for is gone — the image is at " .. rel)
    return
  end
  local inserted = pcall(
    vim.api.nvim_buf_set_text,
    buf,
    pos[1] - 1,
    pos[2],
    sel and sel.erow or pos[1] - 1,
    sel and sel.ecol or pos[2],
    { link }
  )
  if not inserted then
    notify().warn("could not insert the link — the image is at " .. rel)
    return
  end
  place_cursor(win, buf, pos[1] - 1, pos[2], link)

  notify().info("image saved: " .. rel)
end

--- Await the alt-text prompt, asked through lib.nvim's shared dialog (`dialog.input`: the kit's input, `vim.ui.input`
--- natively). Cancelling still inserts the link, just without alt text: by this point the image is already on disk, and a
--- lost link would be the worse surprise than a link without alt text.
---@return string|nil alt empty/nil = no alt text (also nil on cancel)
local function await_alt_text()
  return async_mod().await(function(resume)
    require("lib.nvim.ui.dialog").input({ title = "Alt text (empty = none)" }, function(alt)
      resume(alt)
    end)
  end)
end

--- The second half of `M.run`/`M.screenshot`, after an optional name prompt:
--- produce the image file via `capture(out, cb)` and then optionally ask for
--- alt text. `capture` is interchangeable — `clipboard_to_file` for `:Image
--- paste`, `images.screenshot.capture` for `:Image screenshot` — and everything
--- after it (target path, link, alt text) is identical for both.
---
--- Written against `lib.nvim.async`, not nested callbacks: this is a
--- genuinely linear pipeline (capture -> target path -> move -> optional alt
--- text -> insert link) -- unlike `images.win_clipboard_worker`, which reacts
--- to several independent, sometimes-racing event sources (a stdout stream,
--- a cancellable timeout, process exit) and stays callback-based for exactly
--- that reason (see that module's own header). `async.wrap`/`async.await`
--- add no scheduling of their own on top of `capture`'s/`k.input`'s own
--- callbacks -- they only suspend and resume the coroutine, so every
--- `vim.fn`/`vim.api` call below still only ever runs from a context those
--- callbacks already guarantee is main-loop-safe, the same assumption the
--- pre-async version of this function depended on.
---
--- `capture` writes to a temporary file first, not straight into `paste.dir` —
--- only after a successful capture is the target directory determined
--- (including `find_existing_resource_dir`), created if needed, and the file
--- moved there. If `capture` aborts (no image in the clipboard, a screenshot
--- cancelled with <Esc>), no empty `paste.dir` is left behind either.
---@param buf integer
---@param filename_override string|nil already sanitised; nil = template
---@param capture fun(out: string, cb: fun(ok: boolean, err: string|nil))
---@param path_mode string|nil see `resolve_link_path`; nil = "relative"
---@param sel ImagesNvim.PasteSelection|nil visual selection to replace by the link (its text becomes the alt text)
---@param target ImagesNvim.PasteTarget|nil where the link goes, from before a prompt; nil = the cursor (or `sel`) now
---@param ask boolean|nil the name is the user's: a file that has it already is only replaced after a yes
---@return nil
local function paste_with_name(buf, filename_override, capture, path_mode, sel, target, ask)
  target = target or target_here(sel)
  sel = target.sel
  if not vim.api.nvim_buf_is_loaded(buf) then
    drop(target)
    notify().warn("the document was closed — no image was saved")
    return
  end
  if vim.api.nvim_buf_get_name(buf) == "" then
    drop(target)
    notify().error("the buffer has no file name — save it first")
    return
  end

  local tmp = vim.fn.tempname() .. ".png"
  local async = async_mod()
  local await_capture = async.wrap(capture, 2)

  ---@return boolean|nil linked nil when the paste ended before the link
  local function save_and_link()
    local ok, cap_err = await_capture(tmp)
    if not ok then
      pcall(vim.uv.fs_unlink, tmp)
      notify().warn(cap_err or "paste failed")
      return
    end

    if not vim.api.nvim_buf_is_loaded(buf) then
      notify().warn("the document was closed — the image is only in a temporary file, until Neovim ends: " .. tmp)
      return
    end

    local abs, rel, err, dir, url = target_paths(buf, filename_override, path_mode)
    if not abs or not rel or not dir then
      pcall(vim.uv.fs_unlink, tmp)
      notify().error(err or "cannot determine the target path")
      return
    end

    if ask and vim.uv.fs_lstat(abs) then
      -- the capture took its time: keys typed meanwhile do not answer
      require("images.question").drop_typed()
      if not require("images.export_set").confirm_overwrite(abs) then
        pcall(vim.uv.fs_unlink, tmp)
        notify().info("exists, not overwritten: " .. abs)
        return
      end
    end

    local dir_ok, why = ensure_dir(dir)
    if not dir_ok then
      -- Declined (or revealed in the file tree instead): nothing is written,
      -- nothing inserted. "error" was already reported by the dialog itself.
      pcall(vim.uv.fs_unlink, tmp)
      if why == "cancelled" or why == "filetree" then
        notify().info("cancelled — the image was not saved")
      elseif why ~= "error" then
        notify().error(why or ("could not create the directory: " .. dir))
      end
      return
    end

    if not move_file(tmp, abs) then
      pcall(vim.uv.fs_unlink, tmp)
      notify().error("could not move the file: " .. abs)
      return
    end

    local alt = nil
    if sel then
      alt = sel.text -- the selection IS the alt text: nothing left to ask
    elseif cfg().paste.ask_alt_text then
      alt = await_alt_text()
    end
    insert_link(target, rel, alt, url)
    return true
  end

  async.run(function()
    if not save_and_link() then drop(target) end
  end, nil, { tag = "images.paste" })
end

--- Optionally ask for a file name, then run `paste_with_name` with `capture` as
--- the capture function. The shared core of `M.run` (clipboard) and
--- `M.screenshot` (interactive screen selection) — the two differ only in HOW
--- the image file comes into being.
---
--- `direct_name` comes from `:Image paste {name}` — when set it is used
--- (sanitised) directly and neither the interactive prompt nor
--- `paste.ask_filename` applies: the name was already given at the call site,
--- so there is nothing left to ask.
---@param capture fun(out: string, cb: fun(ok: boolean, err: string|nil))
---@param direct_name string|nil a name already given as a command argument
---@param force_ask boolean|nil  # prompt even when `paste.ask_filename` is off
---@param path_mode string|nil see `resolve_link_path`; nil = "relative"
---@return nil
---@param sel ImagesNvim.PasteSelection|nil
---@param target ImagesNvim.PasteTarget|nil see `paste_with_name`
---@param overwrite boolean|nil replace a file of the given name without asking (`:Image! paste`)
local function capture_with_optional_name(capture, direct_name, force_ask, path_mode, sel, target, overwrite)
  target = target or target_here(sel)
  local buf = target.buf

  if direct_name then
    local sanitized = sanitize_filename(direct_name)
    if not sanitized then
      drop(target)
      notify().error("invalid file name: " .. direct_name)
      return
    end
    paste_with_name(buf, sanitized, capture, path_mode, sel, target, not overwrite)
    return
  end

  -- `force_ask` is how a keymap asks for a name. With `ask_filename` on, the
  -- prompt already happens and this changes nothing; with it off, a bare
  -- keypress previously had no way to name the file at all -- only
  -- `:Image paste {name}` did.
  if not (cfg().paste.ask_filename or force_ask) then
    paste_with_name(buf, nil, capture, path_mode, sel, target)
    return
  end

  local suggested = default_filename(buf)
  require("lib.nvim.ui.dialog").input({ title = "File name", default = suggested }, function(name)
    -- Unlike the alt-text prompt: nothing has been captured or written yet, so cancelling really does mean "do
    -- nothing" rather than "carry on with defaults".
    if name == nil or name == "" then
      drop(target)
      notify().info("cancelled")
      return
    end
    paste_with_name(buf, sanitize_filename(name), capture, path_mode, sel, target, not overwrite)
  end)
end

--- Choose the path mode for the link (see `resolve_link_path`): an explicit
--- `path=...` argument (`:Image paste path=absolute`) wins outright; without
--- one, a configured `paste.default_path_mode` is used silently — default
--- `"relative"`, the only behaviour before this existed, so a plain
--- `:Image paste`/keymap paste stays a one-keypress, no-prompt action.
--- Setting that option to `false` means "ask me every time", and only then
--- does the interactive choice (lib.nvim's shared dialog) appear.
---@param explicit_mode string|nil already given via `path=...`
---@param on_resolved fun(mode: string|nil) mode = nil means "cancelled"
---@return nil
local function resolve_path_mode(explicit_mode, on_resolved)
  if explicit_mode and explicit_mode ~= "" then
    on_resolved(explicit_mode)
    return
  end

  local default_mode = cfg().paste.default_path_mode
  if default_mode and default_mode ~= "" then
    on_resolved(default_mode)
    return
  end

  local choices = {
    { label = "relative to the document", value = "relative" },
    { label = "absolute filesystem path", value = "absolute" },
    { label = "$REPOS_DIR-rooted", value = "repos" },
    { label = "environment-variable-rooted ($NVIM_CONFIG_DIR, $REPOS_DIR, …)", value = "env" },
    { label = "custom prefix…", value = "custom" },
  }

  local function ask_custom_prefix()
    require("lib.nvim.ui.dialog").input({ title = "Custom path prefix" }, function(prefix)
      on_resolved((prefix and prefix ~= "") and prefix or nil)
    end)
  end

  local function handle_choice(choice)
    if not choice then
      on_resolved(nil)
      return
    end
    if choice.value == "custom" then
      ask_custom_prefix()
    else
      on_resolved(choice.value)
    end
  end

  local k = kit()
  if k and k.select then
    k.select({
      items = choices,
      title = "Image link path",
      format_item = function(c)
        return c.label
      end,
      on_select = handle_choice,
      on_cancel = function()
        on_resolved(nil)
      end,
    })
  else
    vim.ui.select(choices, {
      prompt = "Image link path",
      format_item = function(c)
        return c.label
      end,
    }, handle_choice)
  end
end
-- Exposed for tests: drives the interactive choice with a faked kit()/vim.ui.select.
M.resolve_path_mode = resolve_path_mode

---@param buf integer
---@param row integer 0-based
---@param col integer 0-based byte column of a character
---@return integer col the byte column right behind that character (clamped to the line)
local function after_char(buf, row, col)
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  if col >= #line then return #line end
  -- not `vim.fn.strcharpart`: it refuses a line with a NUL byte (E976)
  return col + 1 + vim.str_utf_end(line, col + 1)
end

---@class ImagesNvim.PasteSelection
---@field srow integer 0-based start row
---@field scol integer 0-based start byte column
---@field erow integer 0-based end row
---@field ecol integer 0-based end byte column (exclusive)
---@field text string the selected text, newlines collapsed to single spaces
---@field mark integer|nil extmark that follows the range while the image is captured
---@field raw string|nil the text of the range when it was selected

--- The last visual selection (`'<`/`'>`, any of v, V, CTRL-V) as a range plus
--- its text for the alt text: line breaks (and the indentation behind them)
--- become single spaces so the link stays on one line, and `]`/`[` are escaped
--- so they cannot end the alt text early. A block selection is replaced as its
--- bounding stream (first to last selected character). Nil when there is none
--- or it is empty.
---@param buf integer|nil
---@return ImagesNvim.PasteSelection|nil
function M.visual_selection(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local mode = vim.fn.visualmode()
  if mode == "" then return nil end
  local a = vim.api.nvim_buf_get_mark(buf, "<")
  local b = vim.api.nvim_buf_get_mark(buf, ">")
  if a[1] == 0 or b[1] == 0 then return nil end
  -- Linewise marks carry a huge column (MAXCOL); getregionpos wants a real one.
  for _, m in ipairs({ a, b }) do
    local line = vim.api.nvim_buf_get_lines(buf, m[1] - 1, m[1], false)[1] or ""
    m[2] = math.max(0, math.min(m[2], #line - 1))
  end
  local ok, regions = pcall(vim.fn.getregionpos, { buf, a[1], a[2] + 1, 0 }, { buf, b[1], b[2] + 1, 0 }, { type = mode })
  if not ok or type(regions) ~= "table" or #regions == 0 then return nil end
  local first, last = regions[1][1], regions[#regions][2]
  local lines = {}
  for _, r in ipairs(regions) do
    local row = r[1][2] - 1
    local text = vim.api.nvim_buf_get_text(buf, row, r[1][3] - 1, r[2][2] - 1, after_char(buf, r[2][2] - 1, r[2][3] - 1), {})
    lines[#lines + 1] = vim.trim(table.concat(text, " "))
  end
  local srow, scol = first[2] - 1, first[3] - 1
  local erow, ecol = last[2] - 1, last[3] - 1
  ecol = after_char(buf, erow, ecol) -- exclusive end, behind the last selected character
  local text = table.concat(
    vim.tbl_filter(function(l)
      return l ~= ""
    end, lines),
    " "
  )
  text = text:gsub("%s+", " "):gsub("([%[%]])", "\\%1")
  if text == "" then return nil end
  return { srow = srow, scol = scol, erow = erow, ecol = ecol, text = text }
end

--- Whether the command range `line1,line2` is the last visual selection, i.e. its lines are those of the
--- `'<`/`'>` marks. A plain range such as `:5,7Image paste` has a range count too, but not a selection: the
--- marks then belong to an earlier selection and must not decide what the link replaces.
---@param line1 integer
---@param line2 integer
---@param buf integer|nil
---@return boolean
function M.range_is_selection(line1, line2, buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local a = vim.api.nvim_buf_get_mark(buf, "<")
  local b = vim.api.nvim_buf_get_mark(buf, ">")
  if a[1] == 0 or b[1] == 0 then return false end
  return a[1] == line1 and b[1] == line2
end

--- Save the clipboard image and insert the link at the cursor (or in place of a visual selection).
--- A file that already has the name the user gave is only replaced after a yes (or with `overwrite`).
---@param name string|nil a file name already given (`:Image paste {name}`) — skips any name prompt
---@param force_ask boolean|nil  # prompt for a name even when `ask_filename` is off
---@param path_mode string|nil already given via `path=...` (see `resolve_path_mode`); nil = `paste.default_path_mode`, asked interactively when that is `false`
---@return nil
---@param sel ImagesNvim.PasteSelection|nil a visual selection (see `M.visual_selection`) the link replaces; its text becomes the alt text
---@param overwrite boolean|nil replace a file of the given name without asking
function M.run(name, force_ask, path_mode, sel, overwrite)
  local target = target_here(sel)
  resolve_path_mode(path_mode, function(mode)
    if not mode then
      drop(target)
      notify().info("cancelled")
      return
    end
    capture_with_optional_name(M.clipboard_to_file, name, force_ask, mode, sel, target, overwrite)
  end)
end

-- Exposed for tests: both take `capture` as a parameter, so a fake suffices --
-- no real clipboard and no real interactive screenshot needed.
M.paste_with_name = paste_with_name
M.capture_with_optional_name = capture_with_optional_name

--- Capture an interactive screen selection straight into a file and process it
--- like `M.run` — the everyday case in one step instead of three (launch a
--- screenshot tool by hand, clipboard, `:Image paste`).
---
--- Path mode is deliberately pinned to "relative" here, not threaded through
--- `resolve_path_mode`: `:Image screenshot` has no `path=...` argument (only
--- `:Image paste` does, see `usrcmds.lua`), so it must stay exactly the
--- one-keypress action it always was, unaffected by `paste.default_path_mode`.
---@param force_ask boolean|nil  # prompt for a name even when `ask_filename` is off
---@return nil
function M.screenshot(force_ask)
  local screenshot = require("images.screenshot")
  if not screenshot.available() then
    notify().error(screenshot.unavailable_reason())
    return
  end
  capture_with_optional_name(screenshot.capture, nil, force_ask, "relative")
end

--- Replace an existing image with the clipboard contents, without touching the
--- link. Useful for updating a stale screenshot in place rather than creating a
--- new file and link.
---
--- Writes to a tempname first and only `move_file`s it over `file` once the
--- read fully succeeded — the same pattern `paste_with_name` already uses for
--- a fresh paste, applied here too. `clipboard_to_file` used to be handed
--- `file` directly: on Windows, the persistent worker's `$img.Save(file, ...)`
--- writes straight into it, non-atomically, so a read killed mid-write (the
--- clipboard timeout, or the process dying) could leave `file` truncated —
--- and unlike a failed *paste* (nothing lost, `out` was never anything real),
--- a failed *replace* would corrupt the very image it was supposed to
--- update. Routing through a tempname means the worst case on any failure is
--- an orphaned tempname; `file` itself is only ever touched by `move_file`'s
--- atomic rename, after `ok` is already known to be `true`.
---
--- The clipboard gives a PNG. For a file of another format it is converted
--- first (ImageMagick): PNG bytes named `photo.jpg` are refused by programs that
--- go by the name. Where that is not possible — no ImageMagick, an SVG, no image
--- file at all — the replacement is refused before the clipboard is read.
---@param path string|nil nil = the image under the cursor
---@return nil
function M.replace(path)
  local file, refused, away = require("images.resolve").path_or_cursor(path)
  if away then
    require("images.resolve").ask(away, M.replace)
    return
  end
  if not file then
    notify().warn(refused or "no image under the cursor or at the given path")
    return
  end

  -- a symbolic link is followed when the file is replaced, so the name behind it says the format
  local real = vim.uv.fs_realpath(file) or file
  local format = vim.fn.fnamemodify(real, ":e"):lower()
  local shown = vim.fn.fnamemodify(file, ":~")
  local drawing = require("images.svg").is_svg(real)
  if drawing or not require("images.resolve").is_image(real) then
    local why = drawing and "an SVG holds a drawing, the clipboard a PNG" or "not an image file"
    notify().error(("not replaced: %s (%s)"):format(shown, why))
    return
  end
  if format ~= "png" and not require("images.proc").has_magick() then
    notify().error(("not replaced: %s (writing .%s needs ImageMagick, `magick` not found)"):format(shown, format))
    return
  end

  -- Read before the write, not after: `move_file`'s `fs_rename` replaces
  -- `file`'s directory entry with the tempname's inode outright (same for
  -- its `fs_copyfile`+`fs_rename` fallback -- the staging file is a fresh
  -- one too), so the resulting file has the *new* file's permissions, not
  -- `file`'s -- e.g. a deliberate `chmod 600` would silently become
  -- whatever the OS temp directory's default is. `fs_chmod` afterwards
  -- restores the bits explicitly; harmless no-op-ish on Windows, where
  -- `vim.uv.fs_chmod` has no POSIX mode bits to restore.
  local prior = vim.uv.fs_stat(file)

  local tmp = vim.fn.tempname() .. ".png"
  clipboard_to_file(tmp, function(ok, err)
    if not ok then
      pcall(vim.uv.fs_unlink, tmp)
      notify().warn(err or "replacement failed")
      return
    end
    ---@param new string|nil the finished file, in the format of `file`
    ---@param new_err string|nil
    local function put(new, new_err)
      local moved, move_err = false, new_err
      if new then
        moved, move_err = move_file(new, file)
      end
      if not moved then
        if new then pcall(vim.uv.fs_unlink, new) end
        notify().error(("could not replace the file: %s (%s)"):format(file, move_err or "unknown error"))
        return
      end
      if prior then pcall(vim.uv.fs_chmod, file, prior.mode) end
      notify().info("replaced: " .. shown)
    end
    if format == "png" then return put(tmp) end
    require("images.convert").png_to_temp(tmp, format, function(converted, convert_err)
      pcall(vim.uv.fs_unlink, tmp)
      put(converted, convert_err)
    end)
  end)
end

return M
