---@module 'images.browse'
---@brief Find images in a directory tree and pick one with a live preview.
---@description
--- Unlike `images.scan` (image links in *one buffer*) this module searches the
--- filesystem itself: every image file below a root, linked or not. Three
--- scopes resolve that root — `cfile` (the current file's directory), `cwd`,
--- and `path <dir>` (explicit).
---
--- No dependency on pickers.nvim, though the reason has changed shape since
--- this was written. It used to be that no engine-neutral abstraction could
--- carry a plugin's own live preview across telescope/fzf-lua/snacks; that is
--- no longer true — pickers.nvim draws image entries in its own pickers by
--- consuming `images.integrations.picker` (snacks and telescope; see
--- docs/FEATURES/INTEGRATIONS.md). What it does not carry is this module's own
--- extra: `<Tab>` multi-select whose confirm turns several images into a
--- gallery instead of one display, which lives in the snacks `confirm` handler
--- below. So the direct binding to `snacks.picker` stays (a soft dependency,
--- the same pattern as the guarded which-key probe elsewhere here), falling
--- back to a plain selection without preview when snacks is absent — and the
--- two features sit side by side rather than one replacing the other:
--- `:Image pickers` is the image browser, pickers.nvim previews images on the
--- way past.

local expand_path = require("lib.nvim.cross.fs.expand_path")

local M = {}

---@return ImagesNvim.Config
local function cfg()
  return require("images.config").get()
end

--- Directory names always skipped — independent of `display.browse_exclude`,
--- which the user can extend on top.
---@type table<string, boolean>
local ALWAYS_EXCLUDE = { [".git"] = true }

--- Upper bound on visited entries, as a safety net against a huge `cwd` scan
--- (e.g. accidentally started in the home directory). Not an error, just a
--- quiet stop — the results found so far are still useful.
---@return integer
local function max_entries()
  local ok, config = pcall(require, "images.config")
  if not ok or type(config.get) ~= "function" then return 20000 end
  local n = ((config.get() or {}).display or {}).browse_max_entries
  return (type(n) == "number" and n > 0) and n or 20000
end

--- Collect image files below `root` (breadth-first, iterative rather than
--- recursive — avoids stack depth on deeply nested trees).
---@param root string absolute path
---@param exclude string[]|nil additional directory names to skip
---@param extensions string[] permitted extensions, without the dot
---@return string[] image paths found, sorted
local function walk(root, exclude, extensions)
  local exclude_set = vim.deepcopy(ALWAYS_EXCLUDE)
  for _, name in ipairs(exclude or {}) do
    exclude_set[name] = true
  end

  local ext_set = {}
  for _, e in ipairs(extensions) do
    ext_set[e:lower()] = true
  end

  local found = {}
  local visited = 0
  local stack = { root }
  -- Hoisted out of the loop (ERR-01): the bound is a constant for the whole
  -- walk -- the configuration cannot change while it runs -- so re-deriving
  -- it (a `pcall` + `require` + `config.get()` round trip) on every single
  -- scanned entry only scales the overhead with tree size instead of images
  -- found.
  local limit = max_entries()

  while #stack > 0 do
    local dir = table.remove(stack)
    local handle = vim.uv.fs_scandir(dir)
    if handle then
      while true do
        local name, kind = vim.uv.fs_scandir_next(handle)
        if not name then break end
        visited = visited + 1
        if visited > limit then
          table.sort(found)
          return found
        end
        if kind == "directory" then
          if not exclude_set[name] then stack[#stack + 1] = dir .. "/" .. name end
        elseif kind == "file" then
          local ext = name:match("%.([%w]+)$")
          if ext and ext_set[ext:lower()] then found[#found + 1] = dir .. "/" .. name end
        end
      end
    end
  end

  table.sort(found)
  return found
end
-- Exposed for tests: a pure function, no terminal required.
M.walk = walk

--- How long the file helper's listing is waited for before `walk` answers instead (ms).
M.HELPER_WAIT_MS = 5000

---@return boolean
local function has_helper()
  local ok, helper = pcall(require, "lib.nvim.fs.helper")
  return ok and type(helper.available) == "function" and helper.available() and true or false
end

--- The images through the file helper (`lib.nvim.fs.fast`): one listing in another process (tasks
--- vault, 6 300 entries: 18 ms instead of 210 ms). Same rules as `walk`: the excluded folder names and
--- `.git` are not entered, hidden entries are, `.gitignore` is not read; at most `max_entries()`
--- files are looked at.
---@param root string
---@param exclude string[]
---@param extensions string[]
---@param on_done fun(found: string[]|nil) nil when the listing did not finish
---@return fun() cancel
local function list_with_helper(root, exclude, extensions, on_done)
  local fast = require("lib.nvim.fs.fast")
  local ext_set = {}
  for _, e in ipairs(extensions) do
    ext_set[e:lower()] = true
  end
  local names = vim.deepcopy(exclude)
  names[#names + 1] = ".git"
  local limit = max_entries()
  local found, seen, ended, cancel = {}, 0, false, nil
  ---@param success boolean
  local function finish(success)
    if ended then return end
    ended = true
    if success then table.sort(found) end
    on_done(success and found or nil)
  end
  cancel = fast.list(root, { tier = "helper", ignore = "names", names = names }, function(paths)
    if ended then return end
    for _, path in ipairs(paths) do
      seen = seen + 1
      if seen > limit then
        if cancel then cancel() end
        return finish(true)
      end
      local ext = path:match("%.([%w]+)$")
      if ext and ext_set[ext:lower()] then found[#found + 1] = path end
    end
  end, finish)
  return function()
    ended = true
    cancel()
  end
end

--- `list_with_helper`, waited for. Nil without a helper, or when its listing did not finish; `walk`
--- answers then.
---@param root string
---@param exclude string[]
---@param extensions string[]
---@return string[]|nil
local function via_helper(root, exclude, extensions)
  if not has_helper() then return nil end
  local done, found = false, nil
  local cancel = list_with_helper(root, exclude, extensions, function(listed)
    done, found = true, listed
  end)
  vim.wait(M.HELPER_WAIT_MS, function()
    return done
  end, 2)
  if not done then cancel() end
  return found
end
M.via_helper = via_helper

---@return string[] exclude, string[] extensions
local function configured()
  local c = cfg()
  -- `walk` expects a real list for both and does `ipairs` on each without a
  -- guard of its own (its contract, like `images.scale.fit_cells`'s
  -- `max_cols`/`max_rows`, is that the caller already validated); a wrong
  -- shape here — e.g. `extensions = "png"`, a plausible typo for the list —
  -- would otherwise throw ("bad argument #1 to 'ipairs' (table expected, got
  -- string)", reproduced) on the very next line instead of degrading to the
  -- default (ERR-22). The extension list mirrors `config.DEFAULTS.extensions`.
  local exclude = type(c.display.browse_exclude) == "table" and c.display.browse_exclude or {}
  local extensions = type(c.extensions) == "table" and c.extensions or { "png", "jpg", "jpeg", "gif", "webp", "bmp", "svg" }
  return exclude, extensions
end

--- Collect image files below `root`, using the configured exclusion list and
--- the configured extensions. Holds the editor until the list is complete, see
--- `M.scan_async`.
---@param root string absolute directory path
---@return string[] absolute paths, sorted
function M.scan(root)
  local exclude, extensions = configured()
  return via_helper(root, exclude, extensions) or walk(root, exclude, extensions)
end

--- `M.scan` that does not hold the editor while the file helper lists. Without
--- a helper, and when its listing does not finish, `walk` runs as in `M.scan`,
--- inside this editor.
---@param root string absolute directory path
---@param on_done fun(paths: string[]) runs on the main loop, once, never before this returns
---@return nil
function M.scan_async(root, on_done)
  local exclude, extensions = configured()
  local answered = false
  ---@param found string[]|nil
  local function answer(found)
    if answered then return end
    answered = true
    vim.schedule(function()
      on_done(found or walk(root, exclude, extensions))
    end)
  end
  if not has_helper() then return answer(nil) end
  local timer ---@type uv.uv_timer_t|nil
  local function stop_timer()
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
  end
  local cancel = list_with_helper(root, exclude, extensions, function(found)
    stop_timer()
    answer(found)
  end)
  if answered then return end
  timer = vim.defer_fn(function()
    cancel()
    answer(nil)
  end, M.HELPER_WAIT_MS)
end

--- Resolve the scope argument to a single root directory.
---@param scope string|nil "cfile"|"cwd"|"path"; nil = "cwd"
---@param arg string|nil for scope="path": the target directory
---@return string|nil root normalised (see `images.resolve.normalize_path`)
---@return string|nil err
function M.roots(scope, arg)
  scope = scope or "cwd"
  local resolve = require("images.resolve")

  if scope == "path" then
    if not arg or arg == "" then return nil, "the `path` scope needs a directory: :Image pickers path <dir>" end
    -- expand_path, not vim.fn.expand (SEC-34): `arg` is the raw
    -- `:Image pickers path <dir>` argument the user typed.
    local expanded = vim.fn.fnamemodify(expand_path(arg), ":p")
    if vim.fn.isdirectory(expanded) == 0 then return nil, "not a directory: " .. arg end
    return resolve.normalize_path(expanded)
  end

  if scope == "cfile" then
    local name = vim.api.nvim_buf_get_name(0)
    if name == "" then return nil, "the current buffer has no file path" end
    return resolve.normalize_path(vim.fn.fnamemodify(name, ":p:h"))
  end

  if scope == "cwd" then return resolve.normalize_path(vim.uv.cwd() or vim.fn.getcwd()) end

  return nil, "unknown scope: " .. tostring(scope) .. " (expected cfile|cwd|path)"
end

---@return Lib.Notify.Notifier
local function notify()
  return require("lib.nvim.notify").create("[images]")
end

---@return table|nil # snacks.picker, if installed
local function snacks_picker()
  local ok, picker = pcall(require, "snacks.picker")
  return (ok and type(picker) == "table") and picker or nil
end

--- Whether `snacks.picker` is available — for `:checkhealth images`.
---@return boolean
function M.snacks_available()
  return snacks_picker() ~= nil
end

--- Draw an image against a window's geometry rather than the cursor position
--- (unlike `images.show`) — for the preview inside a picker window whose
--- location the caller does not know itself.
---
--- A thin wrapper around `images.anchor.draw` (the canonical implementation);
--- name and signature stay unchanged because markdown.nvim already consumes
--- this function as public API. A new consumer should call `images.draw()`
--- directly instead -- see docs/FEATURES/INTEGRATIONS.md.
---@param file string
---@param winid integer
---@param factor number|nil 0 < factor <= 1; nil/1 = the full window size.
---            Below 1 centres a correspondingly smaller box inside the window
---            instead of filling it — see `images.scale`, which derives the
---            factor from the real image dimensions for `:Image compare`.
---@param on_done fun(ok: boolean, err: string|nil)|nil see `images.anchor.draw`
---@return boolean ok
local function draw_in_window(file, winid, factor, on_done)
  local position = (factor and factor < 1) and "center" or "full"
  local ok = require("images.anchor").draw(winid, position, file, { scale = factor, on_done = on_done })
  return ok
end
M.draw_in_window = draw_in_window

--- The pictures of a scope: the files below `root`, then those from the net the current buffer links to -- not for
--- `path <dir>`, which names a place on disk. Collecting them asks nobody for a picture.
---@param scope string|nil
---@param root string
---@return string[] files and addresses
function M.candidates(scope, root)
  return vim.list_extend(M.scan(root), M.linked(scope))
end

--- The pictures from the net the current buffer links to, as the scope offers them.
---@param scope string|nil
---@return string[] addresses
function M.linked(scope)
  local out = {}
  if scope == "path" then return out end
  local remote = require("images.remote")
  for _, picture in ipairs(require("images.scan").pictures(0)) do
    if remote.is_remote(picture) then out[#out + 1] = picture end
  end
  return out
end

--- An entry of such a list as it is shown.
---@param root string
---@param picture string file or address
---@return string
function M.entry(root, picture)
  local remote = require("images.remote")
  if remote.is_remote(picture) then return remote.label(picture) .. "  (net)" end
  return picture:sub(#root + 2)
end

--- What the picker shows for the entry the cursor is on: never a request. A picture from the net is its address; in a
--- terminal without pictures a file is drawn as block graphics, as `images.show` does.
---@return fun(ctx: table) preview
local function previewer()
  local canvas ---@type Images.Canvas|nil the block graphics of the entry before
  return function(ctx)
    ctx.preview:reset()
    -- `reset` has emptied the buffer. A picture still on its way is for the entry before.
    if canvas then canvas:clear() end
    local url = ctx.item.url
    if url then
      require("images.terminal").clear()
      local lines = require("images.remote").placeholder(url, "<CR> loads and shows it")
      ctx.preview:set_lines(require("images.canvas").wrap(lines, vim.api.nvim_win_get_width(ctx.win)))
      return
    end
    if require("images.ascii").wanted() then
      local buf = vim.api.nvim_win_get_buf(ctx.win)
      if not canvas or canvas.buf ~= buf then canvas = require("images.canvas").new(buf, "browse") end
      local area = {
        cols = vim.api.nvim_win_get_width(ctx.win),
        rows = vim.api.nvim_win_get_height(ctx.win),
        row_off = 0,
        col_off = 0,
      }
      canvas:paint(ctx.item.file, require("images.canvas").fit_box(ctx.item.file, area), function(ok, err)
        if not ok then ctx.preview:notify(err or "the image cannot be drawn here", "warn", { item = false }) end
      end)
      return
    end
    draw_in_window(ctx.item.file, ctx.win, nil, function(ok)
      if not ok then ctx.preview:notify("the image cannot be drawn here", "warn") end
    end)
  end
end

--- Open a picker with a live image preview via `snacks.picker`.
---@param root string
---@param files string[] files and addresses
local function open_snacks(root, files)
  local Picker = snacks_picker()
  if not Picker then
    notify().error("snacks.picker is not available")
    return
  end

  local items = {}
  for i, path in ipairs(files) do
    -- An address is no `file`: the picker would open it like one, and Neovim's netrw would download it.
    local url = require("images.remote").is_remote(path)
    items[i] = url and { text = M.entry(root, path), url = path } or { text = path, file = path }
  end

  Picker.pick({
    source = "images_browse",
    title = "Images: " .. root,
    items = items,
    format = function(item, picker)
      if item.url then return { { item.text } } end
      return require("snacks.picker.format").file(item, picker)
    end,
    preview = previewer(),
    -- `<Tab>` is snacks' own multi-select key (not wired up by images.nvim).
    -- `picker:selected({fallback=true})` returns the marked results, or — with
    -- nothing marked — the single highlighted one: several images make a
    -- gallery, one makes the ordinary single display.
    confirm = function(picker, item)
      local selected = picker:selected({ fallback = true })
      picker:close()
      if #selected > 1 then
        local paths = {}
        for i, sel in ipairs(selected) do
          paths[i] = sel.url or sel.file
        end
        require("images").gallery(paths)
      elseif item then
        require("images").show(item.url or item.file)
      end
    end,
    -- The overlay belongs to the terminal, not to the picker window — on close
    -- (whether by selection or Esc) it would otherwise linger until the next
    -- full repaint.
    on_close = function()
      require("images.terminal").clear()
    end,
  })
end

--- Fallback without snacks: a plain selection with no live preview, the same
--- pattern as `images.list`.
---@param root string
---@param files string[] files and addresses
local function open_select(root, files)
  ---@param path string
  local function format_item(path)
    return M.entry(root, path)
  end

  local function on_pick(choice)
    if choice then require("images").show(choice) end
  end

  local ok, kit = pcall(require, "ui.kit")
  if ok and kit.select then
    kit.select({ items = files, title = "Images: " .. root, format_item = format_item, on_select = on_pick })
    return
  end

  vim.ui.select(files, { prompt = "Show image", format_item = format_item }, on_pick)
end

--- The picker over what a search found.
---@param root string
---@param files string[] files and addresses
---@return nil
local function present(root, files)
  if #files == 0 then
    notify().info("no images found below: " .. root)
    return
  end

  if not require("images.ascii").wanted() then require("images.guard").check() end

  if M.snacks_available() then
    open_snacks(root, files)
  else
    open_select(root, files)
  end
end

--- Counts `M.open` calls: a listing that ends for an older one is dropped.
---@type integer
local request = 0

--- Search for images below a scope and pick one to display; the pictures from
--- the net the current buffer links to are offered too (`M.candidates`).
---
--- With the file helper the listing runs while the editor goes on, and the
--- picker opens only when the user is still where they asked from
--- (`images.late`); else a message says what was found.
---@param scope string|nil "cfile"|"cwd"|"path"; nil = "cwd"
---@param arg string|nil for scope="path": the target directory
---@return nil
function M.open(scope, arg)
  local root, err = M.roots(scope, arg)
  if not root then
    notify().warn(err or "no root found")
    return
  end

  request = request + 1
  if not has_helper() then return present(root, M.candidates(scope, root)) end

  local mine = request
  local may_open = require("images.late").watch()
  local linked = M.linked(scope) -- of the buffer asked from
  M.scan_async(root, function(found)
    if mine ~= request then return end
    local files = vim.list_extend(found, linked)
    if may_open() then return present(root, files) end
    notify().info(("%d image(s) below %s; run `:Image pickers` again to pick one"):format(#files, root))
  end)
end

return M
