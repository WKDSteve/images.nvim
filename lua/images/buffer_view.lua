---@module 'images.buffer_view'
---@brief Show the picture instead of the bytes when an image file is opened (`display.show_on_open`).
---@description
--- Off by default. When on, a `BufReadCmd` takes over the reading of the raster extensions in `extensions`
--- (never svg: that is text one edits). The buffer holds a short description of the file and is drawn over with
--- the picture, sized to the window.
---
--- **The file is never at risk.** The buffer is `nofile` and not modifiable, so `:w` and `:w!` are refused; it
--- does not hold the bytes, so it could not write the image back anyway. `:w other.png` is refused too
--- (`refuse_writes`): Neovim would write the description into that file. So is `:saveas`, after which the
--- buffer has its name back. `:edit ++bin` (and `nvim -b`) reads
--- the bytes into a normal buffer instead.
---
--- A terminal picture lives in cells Neovim does not know about, so it is drawn again after the events that
--- repaint them (window, tab, resize, focus, a float closing) and removed when its window shows something else.

local M = {}

--- Extensions that stay text although `extensions` lists them.
local TEXT_FORMATS = { svg = true }

---@type table<integer, string> buffers showing a picture, and the file each shows
local views = {}
--- What a picture buffer was called before its last renaming, and the buffers that were listed then.
---@type table<integer, { name: string, listed: table<integer, true> }>
local renamed = {}
--- What was drawn last, to skip a redraw that would only flicker.
---@type string|nil
local drawn = nil
local queued = false
local queued_force = false
--- Files whose draw already failed: said once, because the message is itself a float over the picture whose
--- closing asks for the next draw.
---@type table<string, boolean>
local failed = {}

---@return Lib.Notify.Notifier
local function notify()
  return require("lib.nvim.notify").create("[images]")
end

--- Autocmd patterns for the raster extensions, matching either case (Linux compares names literally).
---@param extensions string[]
---@return string[]
function M.patterns(extensions)
  local out = {}
  for _, ext in ipairs(extensions or {}) do
    if type(ext) == "string" and ext:match("^%w+$") and not TEXT_FORMATS[ext:lower()] then
      out[#out + 1] = "*." .. ext:gsub("%a", function(c)
        return "[" .. c:lower() .. c:upper() .. "]"
      end)
    end
  end
  return out
end

--- The file the picture buffer `buf` shows, nil for any other buffer.
---@param buf integer
---@return string|nil
function M.file_of(buf)
  if buf == 0 then buf = vim.api.nvim_get_current_buf() end
  return views[buf]
end

--- Its own group: it stays with a buffer that shows a picture, also when `register` runs again.
local WRITE_GROUP = "images.buffer_view.write"

--- Take back what `:saveas` did before it writes: it swaps the names of this buffer and of the one it finds
--- or makes for the new file. Afterwards things are as after a refused `:w <other file>`.
---@param ev { buf: integer, match: string }
---@return nil
local function undo_saveas(ev)
  local before = renamed[ev.buf]
  local name = vim.api.nvim_buf_get_name(ev.buf)
  if not before or name == before.name then return end
  -- only `:saveas` writes a `nofile` buffer under its own name; `:w other.png` has renamed nothing. The event has the
  -- name as it was typed, the buffer the one with the links in the folder part followed.
  local real_folder = require("images.resolve").real_folder
  if real_folder(ev.match) ~= real_folder(name) then return end
  local was_listed = false
  for _, other in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(other) == before.name then was_listed = before.listed[other] == true end
  end
  -- wipes the buffer that holds the old name (never a loaded one: `:saveas` refuses that itself) and leaves
  -- one for the new name, unlisted
  vim.api.nvim_buf_set_name(ev.buf, before.name)
  if not was_listed then return end
  for _, other in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(other) == name then vim.bo[other].buflisted = true end
  end
end

--- Refuse `:w <other file>`, `:1,2w <file>` and `:w >> <file>` and `:saveas <file>` from a picture buffer. 'buftype' refuses only
--- `:w` to the buffer's own name; under another one the description would be written, over a picture with `!`.
--- An Ex command, not a Lua callback, so that the message comes without a traceback.
---@param buf integer
---@param why? string what the refusal says (default: the buffer shows the picture)
---@return nil
local function refuse_writes(buf, why)
  local group = vim.api.nvim_create_augroup(WRITE_GROUP, { clear = false })
  vim.api.nvim_clear_autocmds({ group = group, buffer = buf })
  vim.api.nvim_create_autocmd("BufFilePre", {
    group = group,
    buffer = buf,
    callback = function()
      local listed = {}
      for _, other in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[other].buflisted then listed[other] = true end
      end
      renamed[buf] = { name = vim.api.nvim_buf_get_name(buf), listed = listed }
    end,
    desc = "images: remember the name of a picture buffer",
  })
  -- before the refusal below; nested, so that who heard of the new name hears of the old one again
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group,
    buffer = buf,
    nested = true,
    callback = undo_saveas,
    desc = "images: a picture buffer keeps its name",
  })
  vim.api.nvim_create_autocmd({ "BufWriteCmd", "FileWriteCmd", "FileAppendCmd" }, {
    group = group,
    buffer = buf,
    command = ("echoerr '[images] %s'"):format(
      why or "this buffer shows the picture, it does not hold it: copy the file, or :edit ++bin first"
    ),
    desc = "images: the description of a picture is not written to a file",
  })
end

--- `:read` the file into the current buffer under a name the command line leaves alone.
---@param path string
---@return nil
local function read_command(path)
  local copy
  local on_windows = require("lib.nvim.cross.platform.is_windows")()
  -- On Windows nothing keeps a `$HOME` inside a name from being replaced on the command line (and `:read ++edit`
  -- cannot go through nvim_cmd()): such a file is read under a name without one.
  if on_windows and path:find("$", 1, true) then
    copy = vim.fn.tempname()
    local copied, err = vim.uv.fs_copyfile(path, copy)
    if not copied then error(err, 0) end
  end
  local arg = copy or path
  -- Windows does not read a name that begins with ` & ( ) ; ^ behind a backslash separator: `/` there.
  if on_windows then arg = arg:gsub("\\", "/") end
  local ok, err = pcall(vim.cmd, ("silent noautocmd keepalt read ++edit %s %s"):format(vim.v.cmdarg, vim.fn.fnameescape(arg)))
  if copy then vim.uv.fs_unlink(copy) end
  if not ok then error(err, 0) end
end

--- A read that failed leaves no file in the buffer: nothing of it may be written over the file, with `!` neither.
---@param buf integer
---@param path string
---@param err string
---@return nil
local function read_failed(buf, path, err)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    (path:gsub("\n", "?")),
    "",
    "The file could not be read: " .. err:gsub("\n", " "),
    "Try again: :edit ++bin",
  })
  refuse_writes(buf, "this file could not be read, the buffer does not hold it: :edit ++bin to try again")
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].swapfile = false
  vim.bo[buf].readonly = true
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  -- on the next tick: an error message from inside the autocmd would fail the command that opened the file
  vim.schedule(function()
    notify().error(("could not read %s: %s"):format(path, err))
  end)
end

--- The bytes after all (`++bin`, `-b`): what Neovim would have done without this module.
---@param buf integer
---@param path string
---@return nil
local function read_bytes(buf, path)
  views[buf], renamed[buf] = nil, nil
  vim.api.nvim_clear_autocmds({ group = vim.api.nvim_create_augroup(WRITE_GROUP, { clear = false }), buffer = buf })
  vim.bo[buf].buftype = ""
  vim.bo[buf].modifiable = true
  -- Reading a file is nothing `u` can take back: it would leave the empty buffer, one `:w` from an empty file.
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
  -- a failed read of this buffer left it closed
  vim.bo[buf].readonly = false
  local ok, err = pcall(read_command, path)
  if not ok then
    vim.bo[buf].undolevels = undolevels
    return read_failed(buf, path, tostring(err))
  end
  -- `:read` adds below the empty line a fresh buffer starts with.
  vim.api.nvim_buf_set_lines(buf, 0, 1, false, {})
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].modified = false
  vim.api.nvim_exec_autocmds("BufReadPost", { buffer = buf, modeline = false })
end

---@param path string
---@param size integer
---@return string[]
local function describe(path, size)
  local facts = { require("images.info").human_size(size) }
  local px = require("images.pixels").read(path)
  if px and px.width and px.height then table.insert(facts, 1, ("%dx%d px"):format(px.width, px.height)) end
  local lines = { (path:gsub("\n", "?")), "", table.concat(facts, ", "), "" }
  if not require("images.terminal").capability(require("images.config").get().display.assume_supported).ok then
    lines[#lines + 1] = "This terminal cannot show pictures (:checkhealth images)."
  end
  lines[#lines + 1] = "Bytes instead of the picture: :edit ++bin"
  return lines
end

--- Put the picture's placeholder into `buf`, instead of reading the file.
---@param ev { buf: integer, match: string }
---@return nil
local function on_read(ev)
  local buf, path = ev.buf, ev.match
  -- `scp://…`, `fugitive://…`: another reader's business.
  if path:match("^%a[%w+.-]+://") then return end
  -- A new file stays an ordinary empty buffer.
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= "file" then return end

  -- `nvim -b` sets 'binary' globally; `:setlocal binary` asks for one buffer. Either way the bytes are wanted.
  if vim.bo[buf].binary or vim.go.binary or vim.v.cmdarg:find("++bin", 1, true) then return read_bytes(buf, path) end

  views[buf] = path
  refuse_writes(buf)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, describe(path, stat.size))
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = "images_view"
  M.refresh(true)
end

--- Window options under which moving the cursor repaints nothing but the cursor.
---@param win integer
---@return nil
local function quiet_window(win)
  local wo = vim.wo[win][0]
  wo.cursorline = false
  wo.cursorcolumn = false
  wo.number = false
  wo.relativenumber = false
  wo.signcolumn = "no"
  wo.foldcolumn = "0"
  wo.list = false
  wo.wrap = false
  wo.spell = false
  wo.colorcolumn = ""
end

--- Whether a float lies over `win` (the picture would be painted on top of it).
---@param win integer
---@param wins integer[]
---@return boolean
local function covered(win, wins)
  for _, other in ipairs(wins) do
    if other ~= win and vim.api.nvim_win_get_config(other).relative ~= "" then
      if require("images.zen").overlaps(other, win) then return true end
    end
  end
  return false
end

--- Draw the pictures of the current tab page, or remove them when none is left.
---@param force boolean draw even when nothing moved (the cells were repainted)
---@return nil
local function sync(force)
  local wins = vim.api.nvim_tabpage_list_wins(0)
  local targets, key = {}, {}
  for _, win in ipairs(wins) do
    local file = views[vim.api.nvim_win_get_buf(win)]
    if file then
      quiet_window(win)
      if not covered(win, wins) then
        targets[#targets + 1] = { win = win, file = file }
        local pos = vim.api.nvim_win_get_position(win)
        key[#key + 1] =
          table.concat({ win, file, pos[1], pos[2], vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win) }, ",")
      end
    end
  end

  local terminal = require("images.terminal")
  if #targets == 0 then
    if drawn then
      drawn = nil
      terminal.clear()
    end
    return
  end

  if not terminal.capability(require("images.config").get().display.assume_supported).ok then return end

  local signature = table.concat(key, ";")
  if not force and signature == drawn and terminal.is_showing() then return end
  drawn = signature
  terminal.clear()
  for _, target in ipairs(targets) do
    require("images.anchor").draw(target.win, "full", target.file, {
      keep = true,
      -- a float may have opened while a very large picture was shrunk; when it closes, this draws again
      skip_if = function()
        return covered(target.win, vim.api.nvim_tabpage_list_wins(0))
      end,
      on_done = function(ok, err, given_up)
        if given_up then return end
        if ok then
          failed[target.file] = nil
        elseif not failed[target.file] then
          failed[target.file] = true
          notify().error(err or "could not display the image")
        end
      end,
    })
  end
end

--- Bring the screen up to date on the next tick (once per tick, however many events asked).
---@param force boolean
---@return nil
function M.refresh(force)
  queued_force = queued_force or force
  if queued then return end
  queued = true
  vim.schedule(function()
    local f = queued_force
    queued, queued_force = false, false
    sync(f)
  end)
end

--- Register (or, with `display.show_on_open` off, remove) the autocmds.
---@param cfg ImagesNvim.Config
---@return nil
function M.register(cfg)
  local autocmd = require("lib.nvim.bindings.autocmd")
  local group = autocmd.group("images.buffer_view", true)
  if cfg.display.show_on_open ~= true then return end
  local patterns = M.patterns(cfg.extensions)
  if #patterns == 0 then return end

  autocmd.create("BufReadCmd", on_read, {
    group = group,
    pattern = patterns,
    nested = true,
    desc = "images: show an opened image file as a picture",
  })
  -- What only moves or swaps windows redraws when something changed; what repaints the cells redraws always.
  autocmd.create({ "BufEnter", "BufWinEnter", "WinEnter" }, function()
    if next(views) then M.refresh(false) end
  end, { group = group, desc = "images: keep the opened picture with its window" })
  autocmd.create({ "WinResized", "VimResized", "TabEnter", "FocusGained", "WinClosed", "UIEnter" }, function()
    if next(views) then M.refresh(true) end
  end, { group = group, desc = "images: draw the opened picture again" })
  autocmd.create({ "BufWipeout", "BufDelete", "BufUnload" }, function(ev)
    if views[ev.buf] then
      failed[views[ev.buf]] = nil
      views[ev.buf], renamed[ev.buf] = nil, nil
      M.refresh(false)
    end
  end, { group = group, desc = "images: forget a closed picture buffer" })
end

return M
