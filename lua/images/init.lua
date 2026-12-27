---@module 'images'
---@brief Entry point for images.nvim — `:Image` and the public Lua API.
---@description
--- Show images in the terminal without Neovim leaving the terminal.
---
--- The difference to snacks.image and image.nvim: both speak the Kitty graphics
--- protocol exclusively. On native Windows Neovim in WezTerm that is never
--- drawn when it comes from Neovim — this plugin uses the iTerm2 protocol (OSC
--- 1337) instead, which works reliably there.
---
--- Every display function returns a `boolean` and reports errors through
--- `lib.nvim.notify`. The low-level modules (`terminal`, `gallery`, `info`)
--- never notify themselves but return `ok, err` — the decision whether an error
--- reaches the user is made here.
---@see images.terminal for the protocol details and the pitfalls
---@see images.gallery for laying several images out on a grid
---@see images.paste for the clipboard workflow

local M = {}

--- The most recently displayed target, for `:Image next`/`prev`.
---@type { buf: integer, index: integer }|nil
local cursor_state = nil

--- Whether the current image is pinned (no automatic clearing).
---@type boolean
local pinned = false

--- Counts what was asked to be displayed, `M.clear` included: a download that
--- ends after something newer was asked for draws nothing.
---@type integer
local request = 0
--- What the last request still waits for: files that are being converted or shrunk.
---@type Images.Drawable.Wait[]
local converting = {}

--- Another picture is asked for, or none: whatever is still on its way is nobody's.
---@return nil
local function new_request()
  request = request + 1
  local before = converting
  converting = {}
  for _, wait in ipairs(before) do
    wait.cancel()
  end
end

--- Where the user is now, to be asked later whether they are still there. Asked from a dialog (`M.list`), the window
--- closes by itself and says nothing about that.
---@return fun(): boolean
local function still_here()
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local from_document = vim.bo[buf].buftype == "" and vim.api.nvim_win_get_config(win).relative == ""
  return function()
    return not from_document or (vim.api.nvim_get_current_win() == win and vim.api.nvim_get_current_buf() == buf)
  end
end

---@return Lib.Notify.Notifier
local function notify()
  return require("lib.nvim.notify").create("[images]")
end

---@return ImagesNvim.Config
local function cfg()
  return require("images.config").get()
end

--- ui.nvim's optional UI kit. Without it callers fall back to Neovim's own
--- primitives — the kit is a convenience, not a prerequisite.
---@return table|nil
local function kit()
  local ok, k = pcall(require, "ui.kit")
  return ok and k or nil
end

--- Where the user is: the window, its buffer, the cursor and what the window shows.
---@return table
local function whereabouts()
  vim.fn.winline() -- brings the first line up to date after a move that was not drawn yet
  local win, view = vim.api.nvim_get_current_win(), vim.fn.winsaveview()
  return {
    win = win,
    at = { win, vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(win) },
    view = {
      { view.topline, view.topfill, view.leftcol, view.skipcol },
      { vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win) },
    },
  }
end

--- Whether an event only reports late what had happened before the image was shown. Neovim reports a cursor movement
--- and a scrolled window on the next pass of its main loop: the jump of `:Image next`, the way back out of a menu and
--- the click that asked for the image all arrive when it is on the screen.
---@param ev { event: string }
---@param before table the `whereabouts` the image was shown at
---@return boolean
local function is_late_report(ev, before)
  if ev.event == "CursorMoved" or ev.event == "CursorMovedI" then return vim.deep_equal(whereabouts().at, before.at) end
  if ev.event ~= "WinScrolled" then return false end
  for win in pairs(vim.v.event) do
    if win ~= "all" and win ~= tostring(before.win) then return false end
  end
  local now = whereabouts()
  return vim.v.event[tostring(before.win)] ~= nil and now.win == before.win and vim.deep_equal(now.view, before.view)
end

--- Register the autocmds that remove a displayed image again. Nothing happens
--- for pinned images (`M.pin`). Closes an open hover float
--- (`display.hover_mode = "float"`), otherwise the standard overlay — `M.pin`'s
--- un-pin path knows only this one augroup name and therefore need not know
--- which mode is currently active.
---@return nil
local function arm_clear()
  if pinned then return end
  local events = cfg().display.clear_events
  if not events or #events == 0 then return end
  local before = whereabouts()
  require("lib.nvim.bindings.autocmd").create(events, function(ev)
    if is_late_report(ev, before) then return arm_clear() end
    -- The float of block characters takes the shape of its picture once ImageMagick has said the size (an SVG, a
    -- TIFF), and `WinScrolled` reports a new size too: that one is no reason to close it.
    if ev.event == "WinScrolled" and require("images.ascii").only_one_changed(vim.v.event) then return arm_clear() end
    if require("images.hover_float").is_open() then
      require("images.hover_float").close()
    elseif require("images.ascii").is_open() then
      require("images.ascii").close()
    else
      require("images.terminal").clear()
    end
  end, {
    group = require("lib.nvim.bindings.autocmd").group("images.clear", true),
    once = true,
  })
end

--- Call `go` when `file` can be drawn over the text: at once, or when it is converted or shrunk -- if the user is still there
--- then and has asked for nothing else.
---@param file string
---@param go fun(err: string|nil): boolean
---@return boolean ok what `go` returned, true when it has to wait
local function when_drawable(file, go)
  local drawable = require("images.drawable")
  if drawable.ready(file) then return go() end
  converting[#converting + 1] = drawable.wait(file, { still = still_here(), go = go })
  return true
end

---@internal
--- Make room for a view with a window of its own (zen, the gallery window):
--- what a passing `M.show` left goes now. Its clearing autocmds would otherwise
--- fire at the first cursor movement in the new window and take the pictures
--- shown there off the terminal.
---@return nil
function M.end_passing()
  if pinned then return end
  pcall(vim.api.nvim_del_augroup_by_name, "images.clear")
  require("images.hover_float").close()
  require("images.ascii").close()
end

--- Guard before the first draw: can this terminal show images at all? Shared
--- with `images.browse`/`images.zen`, which face the same draw path — see
--- `images.guard` for the reasoning.
---@return nil
local function guard_capability()
  require("images.guard").check()
end

--- Pick a start row such that a block of height `rows` still fits on screen.
--- Without the cap a tall image slides below the bottom edge.
---@param rows integer
---@return integer
local function row_below_cursor(rows)
  -- asked by position: `screenrow()` still answers the old row when the cursor has just jumped
  local row = vim.fn.screenpos(0, vim.fn.line("."), vim.fn.col(".")).row
  local screen_row = row > 0 and row or vim.fn.screenrow()
  return math.max(1, math.min(screen_row + 1, vim.o.lines - rows - 1))
end

-- ── Display ──────────────────────────────────────────────────────────────────

--- Display an image file.
---
--- For an http(s) URL this is asynchronous: the download runs in the background
--- (it used to block until the configured timeout, default 10s) and the display
--- happens in its callback. `true` then means "download started", errors arrive
--- via notify — the same split `M.export` already has.
---
--- An SVG that refers to other files is shown after a question; `opts.typed` says that the user gave this very name,
--- which leaves the question out (`images.svg`).
---@param path string absolute or relative path, or an http(s) URL
---@param opts { typed?: boolean }|nil
---@return boolean ok
function M.show(path, opts)
  new_request()
  local mine = request

  ---@param file string
  ---@return boolean ok
  local function display_file(file)
    local display = cfg().display

    -- The terminal probably cannot do OSC 1337: rather than the warning plus an
    -- ineffective draw attempt, use the block-graphics alternative when
    -- ImageMagick is available and the fallback is not switched off.
    local ascii = require("images.ascii")
    if ascii.wanted() then
      local ok, err = ascii.open(file, display)
      if not ok then
        require("images.source").report(notify(), err or "the ASCII fallback failed")
        return false
      end
      arm_clear()
      return true
    end

    guard_capability()

    if display.hover_mode == "float" then
      if not require("images.hover_float").open(file) then return false end
    else
      -- The box the picture wants inside `max_cols` x `max_rows`, not the box
      -- itself. Handed the whole box, a terminal scales to the WIDTH and lets
      -- the height follow the aspect ratio -- which for anything taller than it
      -- is wide overshoots `max_rows`, the very thing that value is there to
      -- cap, and past the last row scrolls the screen (see `images.anchor`,
      -- where the same fitting is done for a windowed draw, and
      -- `images.terminal`'s module docs for what a scroll costs). Fitting first
      -- also makes `row_below_cursor` exact: it reserves the rows the picture
      -- will actually occupy rather than the most it might.
      --
      -- 60/25 mirror `config.DEFAULTS.display.max_cols`/`max_rows` -- an
      -- invalid configured value degrades to the default instead of reaching
      -- `fit_cells`'s arithmetic as-is (ERR-22).
      local scale = require("images.scale")
      local max_cols = scale.valid_box(display.max_cols, 60)
      local max_rows = scale.valid_box(display.max_rows, 25)
      local shown = when_drawable(file, function(why)
        local cols, rows = scale.fit_cells(max_cols, max_rows, require("images.pixels").read(file))
        local ok, err = why == nil, why
        if ok then
          ok, err = require("images.terminal").draw(file, row_below_cursor(rows), 1, cols, rows)
        end
        if not ok then require("images.source").report(notify(), err or "could not display the image") end
        return ok
      end)
      if not shown then return false end
    end

    arm_clear()
    return true
  end

  ---@param file string
  ---@return boolean ok
  local function admit(file)
    return require("images.svg").admit(file, opts and opts.typed, function()
      if request ~= mine then return false end
      return display_file(file)
    end)
  end

  if require("images.remote").is_remote(path) then
    -- The picture belongs below the link it was asked for.
    local here = still_here()
    require("images.remote").fetch(path, function(fetched, remote_err)
      if request ~= mine then return end
      if not here() then return end
      if not fetched then
        notify().error(remote_err or "could not download the remote image")
        return
      end
      admit(fetched)
    end)
    return true
  end

  local file = require("images.resolve").typed_path(path)
  if not file then
    notify().error("image not found: " .. require("images.remote").scrub(tostring(path)))
    return false
  end

  return admit(file)
end

--- Display the image under the cursor (a markdown link or a file name).
---@return boolean ok
function M.hover()
  local target, err, away = require("images.resolve").under_cursor()
  if away then return require("images.resolve").ask(away, M.show) end
  if not target then
    notify().warn(err or "no image under the cursor")
    return false
  end
  return M.show(target.path)
end

--- The pictures the current buffer links to, every link as often as it is there.
---@param first integer|nil
---@param last integer|nil
---@return string[] files and addresses
local function linked_pictures(first, last)
  local found, _, away = require("images.scan").buffer(0, first, last, { remote = true })
  require("images.scan").tell_away(away)
  return vim.tbl_map(function(target)
    return target.path
  end, found)
end

--- Display several images side by side: straight on the terminal, until the
--- cursor moves. With a picture from the net among them, or as block graphics,
--- in a window with keys instead (`images.board`). A picture from the net is
--- its address there until it is asked for by key.
---@param paths string[]|nil absolute paths and addresses; nil = every image in the buffer
---@param columns integer|nil column count; nil = automatic
---@return boolean ok
function M.gallery(paths, columns)
  if not paths then paths = linked_pictures() end

  if #paths == 0 then
    notify().info("no images to display")
    return false
  end

  new_request()
  local board = require("images.board")
  if require("images.ascii").wanted() or vim.iter(paths):any(require("images.remote").is_remote) then
    return board.open(paths, columns)
  end
  board.close()
  guard_capability()

  local display = cfg().display
  -- The gallery may take up more area than a single display: it is the explicit
  -- overview mode, not the passing glance.
  local height = math.max(6, math.floor(vim.o.lines * 0.7))
  local placements, skipped = require("images.gallery").layout(paths, {
    columns = columns,
    gap = display.gallery_gap,
    top = math.max(1, math.floor((vim.o.lines - height) / 2)),
    left = 1,
    width = vim.o.columns - 2,
    height = height,
  })

  if #placements == 0 then
    notify().warn("not enough room for a gallery — enlarge the window or use fewer images")
    return false
  end

  -- What can be drawn is there at once, an SVG or a very large one follows when it is converted or shrunk.
  local drawable, terminal = require("images.drawable"), require("images.terminal")
  local at_once, later = {}, {}
  for _, place in ipairs(placements) do
    table.insert(drawable.ready(place.file) and at_once or later, place)
  end
  local drawn, errors = 0, {}
  if at_once[1] then
    drawn, errors = terminal.draw_many(at_once)
  end
  local left = #later
  ---@return boolean ok
  local function report()
    if drawn == 0 then
      require("images.source").report(notify(), errors[1] or "could not draw the gallery")
      return false
    end
    if skipped > 0 or #errors > 0 then notify().warn(("%d of %d images not shown"):format(skipped + #errors, #paths)) end
    return true
  end
  if left == 0 and not report() then return false end
  arm_clear()
  for _, place in ipairs(later) do
    when_drawable(place.file, function(why)
      local ok, err = why == nil, why
      if ok then
        ok, err = terminal.draw(place.file, place.row, place.col, place.cols, place.rows)
      end
      if ok then
        drawn = drawn + 1
      else
        errors[#errors + 1] = err or ("skipped: " .. place.file)
      end
      left = left - 1
      if left == 0 then report() end
      return ok
    end)
  end
  return true
end

--- Display the images of a line range side by side. A thin wrapper around
--- `M.gallery` that resolves the range into targets — for `:'<,'>Image gallery`
--- and the ranged case of bare `:Image` (see `bindings/usrcmds.lua`).
---@param first integer 1-based first line
---@param last integer 1-based last line
---@param columns integer|nil column count; nil = automatic
---@return boolean ok
function M.gallery_range(first, last, columns)
  local paths = linked_pictures(first, last)
  if #paths == 0 then
    notify().info("no images in this range")
    return false
  end
  return M.gallery(paths, columns)
end

--- List the buffer's images and pick one to display. Uses ui.nvim's UI kit
--- when present, otherwise `vim.ui.select`.
---@param first integer|nil 1-based first line (for `:'<,'>Image list`)
---@param last integer|nil 1-based last line
---@return nil
function M.list(first, last)
  local remote = require("images.remote")
  local found, missing, away = require("images.scan").buffer(0, first, last, { remote = true })
  missing = require("images.scan").tell_away(away, missing)

  if #missing > 0 then
    notify().warn(("%d image link(s) unresolvable, e.g. %s"):format(#missing, require("images.remote").scrub(missing[1])))
  end
  if #found == 0 then
    notify().info("no images in this buffer")
    return
  end
  -- One picture needs no choice -- unless showing it asks the net: that takes a choice of the user's.
  if #found == 1 and not remote.is_remote(found[1].path) then
    M.show(found[1].path)
    return
  end

  ---@param item ImagesNvim.Target
  local function format_item(item)
    if remote.is_remote(item.path) then return ("%4d  %s  (net)"):format(item.lnum, remote.label(item.path)) end
    return ("%4d  %s"):format(item.lnum, item.raw)
  end

  local k = kit()
  if k and k.select then
    k.select({
      items = found,
      title = "Images in this buffer",
      format_item = format_item,
      on_select = function(choice)
        if choice then M.show(choice.path) end
      end,
    })
    return
  end

  vim.ui.select(found, { prompt = "Show image", format_item = format_item }, function(choice)
    if choice then M.show(choice.path) end
  end)
end

--- Jump to the buffer's next/previous image and display it.
---@param delta integer 1 = forwards, -1 = backwards
---@return boolean ok
function M.step(delta)
  local buf = vim.api.nvim_get_current_buf()
  -- `here`: turning to the next picture looks up no link to another computer
  local found, _, away = require("images.scan").buffer(buf, nil, nil, { here = true })
  if #found == 0 then
    require("images.scan").tell_away(away)
    notify().info("no images in this buffer")
    return false
  end

  local index
  if cursor_state and cursor_state.buf == buf then
    index = cursor_state.index + delta
  else
    -- First call in this buffer: start at the image nearest the cursor rather
    -- than bluntly at 1 — otherwise you jump unexpectedly to the beginning from
    -- the middle of a long document.
    local lnum = vim.api.nvim_win_get_cursor(0)[1]
    index = 1
    for i, t in ipairs(found) do
      if t.lnum <= lnum then index = i end
    end
    if delta > 0 and found[index] and found[index].lnum <= lnum then index = index + delta end
  end

  -- Wrap around rather than bumping into the ends.
  index = ((index - 1) % #found) + 1
  cursor_state = { buf = buf, index = index }

  local target = found[index]
  -- The scan ran over the buffer contents; an edit in the meantime may have put
  -- the line outside the valid range.
  local line_count = vim.api.nvim_buf_line_count(buf)
  pcall(vim.api.nvim_win_set_cursor, 0, { math.min(target.lnum, line_count), 0 })
  vim.cmd.redraw() -- first the text the jump scrolled to, then the image on top of it
  return M.show(target.path)
end

-- ── Metadata, clipboard, clearing ────────────────────────────────────────────

--- Counts `M.info` calls: a late answer for an older one is dropped.
---@type integer
local info_request = 0

---@param data Images.Info
---@param window boolean whether a window may open for it, else it is only said
---@return nil
local function show_info(data, window)
  local lines = require("images.info").lines(data)
  local k = window and kit() or nil
  if k and k.viewer then
    k.viewer({ title = "Image info", message = lines })
  else
    notify().info(table.concat(lines, "\n"))
  end
end

--- Display an image's metadata.
---
--- ImageMagick is asked in the background: for a file not asked about before the answer comes later. It opens its
--- window only when the user is still where they asked from (`images.late`), else it is said as a message.
---@param path string|nil nil = the image under the cursor
---@return boolean ok  true = shown, or asked for; false = no image or no such file
function M.info(path)
  local file, why, away = require("images.resolve").path_or_cursor(path)
  if away then return require("images.resolve").ask(away, M.info) end
  if not file then
    notify().warn(why or "no image found")
    return false
  end

  info_request = info_request + 1
  local mine = info_request
  local info = require("images.info")

  local known = info.known(file)
  if known then
    show_info(known, true)
    return true
  end
  if not vim.uv.fs_stat(file) then
    notify().error("file not found: " .. file)
    return false
  end

  local may_open = require("images.late").watch()
  info.collect_async(file, function(data, err)
    if mine ~= info_request then return end
    if not data then
      notify().error(err or "metadata not readable")
      return
    end
    show_info(data, may_open())
  end)
  return true
end

--- Save the clipboard image and link it.
---@param name string|nil a file name already given — skips any name prompt
---@param force_ask boolean|nil  # prompt for a name even when `ask_filename` is off
---@param path_mode string|nil "relative"|"absolute"|"repos"|a custom prefix, already given as `:Image paste`'s `path=...`; nil = `paste.default_path_mode`, asked interactively (ui.kit.select) when that is `false`
---@param selection ImagesNvim.PasteSelection|nil a visual selection to replace by the link, its text as alt text (`images.paste.visual_selection`)
---@param overwrite? boolean replace a file of the given name without asking
---@return nil
function M.paste(name, force_ask, path_mode, selection, overwrite)
  require("images.paste").run(name, force_ask, path_mode, selection, overwrite)
end

--- Capture a screen selection interactively, save it and link it — the same
--- route as `M.paste`, only that the image file comes from a screen selection
--- rather than the clipboard. Returns immediately; the result arrives
--- asynchronously, see `images.screenshot`.
---@param force_ask boolean|nil  # prompt for a name even when `ask_filename` is off
---@return nil
function M.screenshot(force_ask)
  require("images.paste").screenshot(force_ask)
end

--- Replace an existing image with the clipboard contents, without touching the
--- link.
---@param path string|nil nil = the image under the cursor
---@return nil
function M.replace(path)
  require("images.paste").replace(path)
end

--- Whether the file made from `source` (a copy, the PDF of an export) may be written to `out`: a file that is there is replaced only after a yes, and not
--- at all where nobody can answer. `overwrite` (the command's `!`, `--yes` of an export) replaces it unasked.
---@param source string
---@param out string
---@param overwrite boolean|nil
---@return boolean
local function may_write(source, out, overwrite)
  -- the source under another spelling is `convert`'s own refusal ("is already png"), nothing to ask about
  local resolve = require("images.resolve")
  if overwrite or not vim.uv.fs_lstat(out) then return true end
  if resolve.normalize_path(out):lower() == resolve.normalize_path(source):lower() then return true end
  if #vim.api.nvim_list_uis() > 0 then
    require("images.question").drop_typed()
    if require("images.export_set").confirm_overwrite(out) then return true end
  end
  notify().info("exists, not overwritten: " .. out)
  return false
end

--- Export an image as a PDF next to the source file — the opposite direction of
--- pdfport.nvim's "PDF page as an image" (still open there). Runs through pdfport.nvim (losslessly via img2pdf) when
--- installed and available; otherwise through `magick` — both paths
--- asynchronous, see `images.convert.to_pdf`.
---
--- A directory or a glob (`shots/*.png`, `shots/**/*.jpg`) as `path` goes to `M.export_set`: every image in it,
--- in natural order, as one multi-page PDF.
---@param path string|nil nil = the image under the cursor
---@param out string|nil target PDF for a directory/glob export
---@param opts? { yes?: boolean, typed?: boolean, overwrite?: boolean } `yes` skips the question for a large set and, like `overwrite` (the command's `!`), the one before an existing PDF is replaced; `typed`: the user gave this very name, so a file that is not read unasked (`images.svg.admit_write`) is not asked about either
---@return boolean ok  true = the export was started (the result arrives
---asynchronously via notify on both paths); false = never started at all (no
---image found)
function M.export(path, out, opts)
  -- `?` in an address is no glob
  local remote = path ~= nil and require("images.remote").is_remote(path)
  if not remote and require("images.export_set").is_set(path) then return M.export_set(path, out, opts) end
  local file, why, away = require("images.resolve").path_or_cursor(path)
  if away then
    return require("images.resolve").ask(away, function(picked)
      M.export(picked, out, opts)
    end)
  end
  if not file then
    notify().warn(why or "no image under the cursor or at the given path")
    return false
  end

  return require("images.svg").admit_write({ file }, opts and opts.typed, function()
    local target = require("images.convert").copy_path(file, nil, "pdf")
    if not may_write(file, target, opts and (opts.yes or opts.overwrite)) then return false end
    require("images.convert").to_pdf(file, function(ok, out_path_or_err)
      if ok then
        notify().info("exported: " .. vim.fn.fnamemodify(out_path_or_err, ":~"))
      else
        notify().error(out_path_or_err or "export failed")
      end
    end)

    return true
  end)
end

---One multi-page PDF of `paths`, reported through notify.
---@param paths string[]
---@param out string|nil
---@param yes? boolean replace an existing `out` without asking
---@return boolean started
local function export_paths(paths, out, yes)
  -- Not `vim.fn.expand`: it reads `[…]`, `%`, `#` and 'wildignore' into a name that is only a name.
  local target = out and require("lib.nvim.cross.fs.expand_path")(out) or nil
  -- a name the user typed may be a PDF that is kept; a wrong ending is refused further down, not asked about
  if target and not yes and target:lower():match("%.pdf$") and vim.uv.fs_stat(target) then
    if not require("images.export_set").confirm_overwrite(target) then
      notify().info("exists, not overwritten: " .. target)
      return false
    end
  end
  return require("images.svg").admit_write(paths, false, function()
    -- the name nobody typed is as likely to be there as that of one image
    if not target and not may_write(paths[1], require("images.convert").multi_path(paths), yes) then return false end
    local err = require("images.convert").to_pdf_multi(paths, target, function(ok, result)
      if ok then
        notify().info(("exported %d image(s): %s"):format(#paths, vim.fn.fnamemodify(result, ":~")))
      else
        notify().error(result or "export failed")
      end
    end)
    return err == nil
  end)
end

--- The images of a line range as one multi-page PDF, pages in the order of the links in the buffer. A link that is
--- not a readable image is skipped with a warning; remote URLs are not exported (download them first).
---@param first integer 1-based first line
---@param last integer 1-based last line
---@param out string|nil target PDF; nil = next to the first image
---@param opts? { yes?: boolean, overwrite?: boolean } either one: replace an existing `out` without asking
---@return boolean ok  true = the export was started
function M.export_range(first, last, out, opts)
  local found, missing, away = require("images.scan").buffer(0, first, last)
  missing = require("images.scan").tell_away(away, missing)
  if #missing > 0 then
    notify().warn(("%d image link(s) unresolvable, e.g. %s"):format(#missing, require("images.remote").scrub(missing[1])))
  end
  local paths = {}
  for _, t in ipairs(found) do
    if type(t.path) == "string" and not t.path:match("^https?://") then paths[#paths + 1] = t.path end
  end
  if #paths == 0 then
    notify().info("no local images in this range")
    return false
  end
  return export_paths(paths, out, opts and (opts.yes or opts.overwrite))
end

--- Every image a directory or glob names as one multi-page PDF, in natural order (`page2` before `page10`). Nothing
--- matching is a message, not an empty PDF; above `export.confirm_over` files it asks first (`opts.yes` skips that).
---@param spec string a directory or a glob
---@param out string|nil target PDF; nil = next to the first image
---@param opts? { yes?: boolean, overwrite?: boolean } `overwrite`: replace an existing `out` without asking
---@return boolean ok  true = the export was started
function M.export_set(spec, out, opts)
  local set = require("images.export_set")
  local files, refused = set.collect(spec)
  if refused then
    notify().warn(refused)
    return false
  end
  if #files == 0 then
    notify().info("no images match " .. spec)
    return false
  end
  local limit = (require("images.config").get().export or {}).confirm_over
  if type(limit) ~= "number" then limit = 50 end
  if limit > 0 and #files > limit and not (opts and opts.yes) and not set.confirm(#files) then
    notify().info("export cancelled")
    return false
  end
  return export_paths(files, out, opts and (opts.yes or opts.overwrite))
end

--- Write a resized copy of an image next to the source
--- ("photo.png" -> "photo.scaled.png"); the original stays untouched.
---
--- The command is `:Image scale` and this function is `M.scale`, while the
--- module underneath is `images.convert.resize` — the difference is
--- deliberate, see that module's docs: `images.scale` is a different file
--- entirely (display arithmetic) and prose about it has to keep meaning one
--- thing.
---@param spec string geometry: "50%", "800x600", "800x", "x600", "800x600!" or "800"
---@param path string|nil nil = the image under the cursor
---@param opts { typed?: boolean, overwrite?: boolean }|nil `typed` as for `M.export`; `overwrite`: replace an existing copy unasked
---@return boolean ok  true = the resize was started (the result arrives
---asynchronously); false = never started (no image found, or an existing copy is kept)
function M.scale(spec, path, opts)
  local file, why, away = require("images.resolve").path_or_cursor(path)
  if away then
    return require("images.resolve").ask(away, function(picked)
      M.scale(spec, picked, opts)
    end)
  end
  if not file then
    notify().warn(why or "no image under the cursor or at the given path")
    return false
  end

  return require("images.svg").admit_write({ file }, opts and opts.typed, function()
    local convert = require("images.convert")
    -- a size that is refused further down is not asked about
    if convert.valid_geometry(spec) and not may_write(file, convert.copy_path(file, "scaled"), opts and opts.overwrite) then
      return false
    end
    require("images.convert").resize(file, spec, function(out_path, err)
      if not out_path then
        notify().error(err or "resize failed")
        return
      end
      notify().info("scaled: " .. vim.fn.fnamemodify(out_path, ":~"))
    end)

    return true
  end)
end

--- Write a smaller copy of an image next to the source
--- ("photo.png" -> "photo.optimised.png"); the original stays untouched.
---
--- Reports the size change in both directions, including the case where there
--- was none — a copy that did not get smaller is deleted rather than left
--- lying next to the original, see `images.convert.optimise`.
---@param path string|nil nil = the image under the cursor
---@param opts { quality?: integer, typed?: boolean, overwrite?: boolean }|nil  quality 1-100 for lossy formats; omitted = keep the source's; `typed` as for `M.export`; `overwrite`: replace an existing copy unasked
---@return boolean ok  true = the optimisation was started; false = no image found, or an existing copy is kept
function M.optimise(path, opts)
  local file, why, away = require("images.resolve").path_or_cursor(path)
  if away then
    return require("images.resolve").ask(away, function(picked)
      M.optimise(picked, opts)
    end)
  end
  if not file then
    notify().warn(why or "no image under the cursor or at the given path")
    return false
  end

  local human = require("images.info").human_size

  return require("images.svg").admit_write({ file }, opts and opts.typed, function()
    local out = require("images.convert").copy_path(file, "optimised")
    if not may_write(file, out, opts and opts.overwrite) then return false end
    require("images.convert").optimise(file, opts, function(out_path, err, before, after)
      if err then
        notify().error(err)
        return
      end
      if not out_path then
        -- Not an error: the file was already as small as this can make it. Said
        -- plainly, with the numbers, because "nothing happened" without them
        -- reads like a failure.
        notify().info(
          ("%s is already optimal (%s, best attempt %s) — nothing written"):format(
            vim.fn.fnamemodify(file, ":t"),
            human(before or 0),
            human(after or 0)
          )
        )
        return
      end
      local saved = (before or 0) - (after or 0)
      notify().info(
        ("optimised: %s (%s -> %s, %s smaller)"):format(
          vim.fn.fnamemodify(out_path, ":~"),
          human(before or 0),
          human(after or 0),
          human(saved)
        )
      )
    end)

    return true
  end)
end

--- Write a copy of an image in another format, on the same stem
--- ("photo.jpg" -> "photo.png"); the original stays untouched.
---
--- `pdf` as a target runs through the same route as `M.export`, pdfport.nvim
--- included — see `images.convert.to_format`.
---@param format string target extension without the dot, see `images.convert.target_formats`
---@param path string|nil nil = the image under the cursor
---@param opts { typed?: boolean, overwrite?: boolean }|nil `typed` as for `M.export`; `overwrite`: replace an existing file unasked
---@return boolean ok  true = the conversion was started; false = no image found, or an existing file is kept
function M.convert(format, path, opts)
  local file, why, away = require("images.resolve").path_or_cursor(path)
  if away then
    return require("images.resolve").ask(away, function(picked)
      M.convert(format, picked, opts)
    end)
  end
  if not file then
    notify().warn(why or "no image under the cursor or at the given path")
    return false
  end

  return require("images.svg").admit_write({ file }, opts and opts.typed, function()
    local out = require("images.convert").copy_path(file, nil, format)
    if not may_write(file, out, opts and opts.overwrite) then return false end
    require("images.convert").to_format(file, format, function(out_path, err)
      if not out_path then
        notify().error(err or "conversion failed")
        return
      end
      notify().info("converted: " .. vim.fn.fnamemodify(out_path, ":~"))
    end)

    return true
  end)
end

--- Read the text out of an image — or out of the one under the cursor — and
--- open it in a scratch split.
---
--- A split, not `kit.viewer` (which `M.info` uses) and not a `make_scratch`
--- float (which `M.zen` uses): both of those are for *looking at* something.
--- Recognised text is raw material — you correct a misread character, select a
--- paragraph and hit `:Translate`, yank a stack trace, `:w` it next to the
--- case. A read-only popup that closes on `q` is wrong for every one of those.
---
--- The buffer is named after the source image and reused, so running this
--- twice on the same screenshot replaces the previous result instead of
--- stacking a second window; two different images get two buffers.
--- `filetype=markdown` is what makes `language.nvim`'s spell checking and
--- `:Translate` treat the contents as prose without any further wiring.
---@param path string|nil nil = the image under the cursor
---@param opts { lang?: string, args?: string[], upscale?: boolean|number }|nil  nil = the configured `ocr` settings
---@return boolean ok  true = OCR was started (the result arrives asynchronously);
---false = never started at all (no image found)
function M.ocr(path, opts)
  local file, why, away = require("images.resolve").path_or_cursor(path)
  if away then
    return require("images.resolve").ask(away, function(picked)
      M.ocr(picked, opts)
    end)
  end
  if not file then
    notify().warn(why or "no image under the cursor or at the given path")
    return false
  end

  local ocr = require("images.ocr")
  return require("images.svg").admit(file, opts and opts.typed, function()
    ocr.run(file, opts, function(text, err, notice)
      -- The run went ahead in a reduced form (`ocr.upscale` without ImageMagick):
      -- worth a warning either way, since it may be why the text reads badly.
      if notice then notify().warn(notice) end
      if not text then
        notify().error(err or "OCR failed")
        return
      end

      -- the whole path: `a/shot.png` and `b/shot.png` are two images
      local name = vim.fn.fnamemodify(file, ":p:~"):gsub("\\", "/")
      require("lib.nvim.window.open_named_scratch")("images://ocr/" .. name, ocr.to_lines(text), {
        filetype = "markdown",
        split = "below",
        modifiable = true,
      })
    end)

    return true
  end)
end

--- Open an image — or the one under the cursor — in redaction mode, a zen
--- window: mark boxes (left-button drag, or `v` + hjkl + `<CR>`), black them
--- out with `w` and save as a new file; the original stays unchanged.
---@param path string|nil nil = the image under the cursor
---@return boolean ok
function M.redact(path)
  return require("images.redact").open(path)
end

--- How long a list nobody was there to see is shown without a new search, in milliseconds.
local KEEP_FOUND_MS = 5 * 60 * 1000
--- What a search found whose user had gone on elsewhere when it ended.
---@type { buf: integer, name: string, orphans: Images.Orphan[], root: string|nil, at: integer }|nil
local found_orphans = nil

--- Find image files in the target directory that no document of the project links
--- any more, and offer to move one to the trash. Only after explicit confirmation —
--- *finding* orphaned images should be risk-free, even if `:Image orphans` is
--- run twice by accident. A file the trash does not take stays where it is; deleting for good
--- is `:Image! orphans` (`opts.permanent`), which needs someone to answer its question.
---
--- The search runs in slices while the editor goes on (`images.orphan_job`: one at a time, and
--- `:Image orphans cancel` stops it). The list opens only for somebody who still waits for it.
---@param opts? { permanent?: boolean }
---@return nil
function M.orphans(opts)
  local permanent = opts ~= nil and opts.permanent == true
  if permanent and #vim.api.nvim_list_uis() == 0 then
    notify().warn("nothing is deleted for good without a user interface to ask in")
    return
  end
  local job, question = require("images.orphan_job"), require("images.question")
  local buf = vim.api.nvim_get_current_buf()

  ---@param o Images.Orphan
  local function format_item(o)
    return o.rel
  end

  ---Move or delete `choice`: it is unused and was so a moment ago.
  ---@param choice Images.Orphan
  local function remove(choice)
    if permanent then
      local ok, err, left = require("images.orphans").delete(choice.path, choice.stamp)
      if ok then
        notify().info("deleted for good: " .. choice.rel)
      else
        local advice = left and require("images.orphans").advice(choice.path, left) or ""
        notify().error(("could not delete: %s (%s)%s"):format(choice.rel, err, advice ~= "" and ", " .. advice or ""))
      end
      return
    end
    require("images.orphans").trash(choice.path, choice.stamp, function(ok, err, left)
      if ok then
        notify().info("moved to the trash: " .. choice.rel)
      else
        local advice = require("images.orphans").advice(choice.path, left)
        notify().error(("not moved to the trash: %s (%s)%s"):format(choice.rel, err, advice ~= "" and ", " .. advice or ""))
      end
    end)
  end

  ---@param choice Images.Orphan|nil
  local function on_pick(choice)
    if not choice then return end
    local without = not permanent and require("images.orphans").without_trash(choice.path)
    if without then
      local advice = require("images.orphans").advice(choice.path)
      notify().warn(("no trash for %s (%s), %s"):format(choice.rel, without, advice))
      return
    end

    ---@param confirmed boolean
    local function delete_if_confirmed(confirmed)
      if not confirmed then return end
      -- the list is as old as the questions: a document written meanwhile may link the image
      local started = job.start("making sure no document links " .. choice.rel, function(finish)
        return require("images.orphans").search(buf, finish, { steady = true })
      end, function(still, why)
        if not still then return end -- stopped
        local unused = vim.iter(still):any(function(o)
          return o.path == choice.path
        end)
        if unused then return remove(choice) end
        notify().warn(("not deleted: %s (%s)"):format(choice.rel, why or "linked by now, or gone"))
      end)
      if not started then notify().warn("not deleted: " .. choice.rel) end
    end

    local text = permanent and "Delete '%s' for good? It does not go to the trash." or "Move '%s' to the trash?"
    question.ask(text:format(choice.rel), permanent and "delete for good" or "move to the trash", delete_if_confirmed)
  end

  ---@param orphans Images.Orphan[]
  ---@param root string|nil
  local function offer(orphans, root)
    local k = kit()
    local title = ("%d orphaned image(s)"):format(#orphans)
    if root then title = ("%s, no link below %s"):format(title, vim.fn.fnamemodify(root, ":~")) end
    question.drop_typed() -- what was typed during the search picks nothing
    if k and k.select then
      k.select({ items = orphans, title = title, format_item = format_item, on_select = on_pick })
    else
      vim.ui.select(orphans, { prompt = title, format_item = format_item }, on_pick)
    end
  end

  local name = vim.api.nvim_buf_get_name(buf)
  local kept = found_orphans
  if kept and kept.buf == buf and kept.name == name then
    found_orphans = nil
    local there = vim.tbl_filter(function(o)
      return o.stamp ~= nil and require("images.orphans").stamp(o.path) == o.stamp
    end, kept.orphans)
    if #there > 0 and (vim.uv.hrtime() - kept.at) / 1e6 < KEEP_FOUND_MS then return offer(there, kept.root) end
  end

  local place ---@type Images.Place
  -- not before the menu or command line this was called from is gone
  vim.schedule(function()
    place = question.place()
  end)
  job.start("looking for orphaned images", function(finish)
    return require("images.orphans").search(buf, finish)
  end, function(orphans, reason, root)
    if not orphans then return end -- stopped
    if reason then
      notify().warn("cannot look for orphaned images, " .. reason)
    elseif #orphans == 0 then
      notify().info("no orphaned images found")
    elseif question.still_there(place, true) then
      offer(orphans, root)
    else
      -- the list would take the keys that are meant for what the user does now
      found_orphans = { buf = buf, name = name, orphans = orphans, root = root, at = vim.uv.hrtime() }
      notify().info(
        ("%d orphaned image(s) found for %s, `:%s orphans` there shows them"):format(
          #orphans,
          vim.fs.basename(name),
          require("images.config").get().command or "Image"
        )
      )
    end
  end)
end

--- Browse images below a scope and pick one, with a live preview when
--- snacks.picker is installed.
---@param scope string|nil "cfile"|"cwd"|"path"; nil = "cwd"
---@param arg string|nil for scope="path": the target directory
---@return nil
function M.browse(scope, arg)
  require("images.browse").open(scope, arg)
end

--- Show the image under the cursor (or at `path`) in a large, editable window —
--- it survives a hover popup (from snacks, say) opening alongside it, see
--- `images.zen`. `opts.width`/`opts.height` (fractions) open it at a size of
--- its own; `display.zen.keys` grow/shrink it from there. `opts.viewport =
--- false` leaves out zoom, pan, mouse, selection and save/copy.
---@param path string|nil nil = the image under the cursor
---@param opts { width?: number, height?: number, viewport?: boolean, typed?: boolean }|nil `typed` as for `M.show`
---@return boolean ok
function M.zen(path, opts)
  return require("images.zen").open(path, opts)
end

---@internal
--- The draw of `M.draw`, for a file that may be shown.
---@param target integer|nil
---@param position string
---@param file string absolute path
---@param opts Images.Anchor.Opts|nil
---@return boolean ok
---@return string|nil err
local function draw_file(target, position, file, opts)
  guard_capability()

  opts = opts or {}
  local user_on_done = opts.on_done
  local merged_opts = vim.tbl_extend("force", opts, {
    -- `images.anchor.draw` calls this exactly once in every case — synchronously
    -- when `target` cannot be resolved or `defer` is unset, otherwise as soon as
    -- the deferred attempt has settled. A failure therefore reaches the user
    -- either way, not only on the immediate path.
    on_done = function(ok, err)
      if not ok then require("images.source").report(notify(), err or "could not display the image") end
      if user_on_done then user_on_done(ok, err) end
    end,
  })

  return require("images.anchor").draw(target, position, file, merged_opts)
end

--- Reliably draw an image — or the one under the cursor — in a window (or the
--- window showing a buffer) at a named position. Unlike `M.show` (always the
--- current window, below the cursor) or `M.zen`/`M.hover_float` (fixed windows
--- with a lifecycle of their own), this function fixes the position itself —
--- for callers that want to know exactly where the image lands, e.g. other
--- plugins that already have a window open.
---
--- No remote images: the caller asks for a picture at a place, not the user for
--- that picture (see `images.remote`).
---@param target integer|nil window or buffer handle; nil/0 = current window
---@param position string see `images.scale.POSITIONS` ("full", "center", "top-left", …)
---@param path string|nil nil = the image under the cursor
---@param opts Images.Anchor.Opts|nil
---@param typed boolean|"cursor"|nil true: as for `M.show`; "cursor": a path the user pointed at; nil: an SVG with references at a given `path` is left out, not asked about
---@return boolean ok for `opts.defer = true`: whether the call was accepted, not whether anything was drawn yet
---@return string|nil err
function M.draw(target, position, path, opts, typed)
  local file, why, away = require("images.resolve").path_or_cursor(path)
  if away then
    return require("images.resolve").ask(away, function(picked)
      M.draw(target, position, picked, opts, typed or (not path and "cursor") or nil)
    end)
  end
  if not file then
    notify().warn(why or "no image under the cursor or at the given path")
    return false, why or "no image found"
  end

  -- A command of the user: the picture under the cursor, or a name they gave. Everyone else draws by themselves.
  if not path or typed then
    return require("images.svg").admit(file, typed == true, function()
      return draw_file(target, position, file, opts)
    end)
  end
  return draw_file(target, position, file, opts)
end

--- Pick two images below a scope and compare them side by side.
---@param scope string|nil "cfile"|"cwd"|"path"; nil = "cwd"
---@param arg string|nil for scope="path": the target directory
---@return nil
function M.compare(scope, arg)
  require("images.compare").open(scope, arg)
end

--- A short status line indicator: empty when no image is displayed. For
--- lualine: `{ require("images").statusline }`.
---@param opts { icon?: string, pinned_suffix?: string }|nil
---@return string
function M.statusline(opts)
  opts = opts or {}
  if not require("images.terminal").is_showing() then return "" end
  local icon = opts.icon or "🖼"
  if pinned then return icon .. (opts.pinned_suffix or "📌") end
  return icon
end

--- Turn automatic clearing for the current image on or off.
---@param on boolean|nil nil = toggle
---@return boolean pinned the new state
function M.pin(on)
  if on == nil then
    pinned = not pinned
  else
    pinned = on and true or false
  end

  if pinned then
    -- Withdraw any clearing autocmds already armed, or the next cursor movement
    -- would clear the image that was just pinned.
    pcall(vim.api.nvim_del_augroup_by_name, "images.clear")
    notify().info("image pinned — `:Image clear` removes it")
  else
    notify().info("the image will be removed on the next cursor movement")
    arm_clear()
  end
  return pinned
end

--- Remove the displayed images, including an open zen window or hover float.
---@return nil
function M.clear()
  pinned = false
  new_request()
  cursor_state = nil
  require("images.zen").close()
  require("images.board").close()
  require("images.hover_float").close()
  require("images.ascii").close()
  require("images.terminal").clear()
end

--- Run the capability check again. Needed when `assume_supported` was set after
--- the fact -- otherwise the memoized result stands. Also asks the terminal
--- again when its XTVERSION probe went unanswered or was never sent; that
--- reply arrives asynchronously, so a second `:Image check` reports it.
---@return Images.Capability
function M.recheck()
  require("images.guard").reset()
  require("images.terminal").reset_capability()
  local display = require("images.config").get().display
  local xtversion = require("images.xtversion")
  if display.terminal_probe ~= false then xtversion.start() end
  local cap = require("images.terminal").capability(display.assume_supported)
  local lines = { require("images.terminal").describe(cap, xtversion.status()) }
  if cap.conflict then lines[#lines + 1] = "conflict: " .. cap.conflict end
  if cap.ok and not cap.conflict then
    notify().info(table.concat(lines, "\n"))
  else
    if not cap.ok then vim.list_extend(lines, { cap.reason or "", cap.hint or "" }) end
    notify().warn(table.concat(lines, "\n"))
  end
  return cap
end

--- Draw the test card and report what the terminal probe found, in one step:
--- `recheck()` (capability + XTVERSION status) followed by `show` of a generated
--- card. Whether the card is actually visible stays the user's call.
---@return boolean drawn  true = the card was handed to `show`
function M.selftest()
  local cap = M.recheck()
  if not cap.ok then
    return false -- recheck already said why
  end
  local cols, rows = 24, 12
  local card, err = require("images.testcard").write(cols, rows, require("images.scale").CELL_ASPECT)
  if not card then
    notify().error(err or "could not write the test card")
    return false
  end
  -- The terminal has read the file long before this; the delay only keeps a slow draw from losing it.
  vim.defer_fn(function()
    pcall(os.remove, card)
  end, 30000)
  notify().info("test card drawn: do you see it, sharp and uncropped? (:Image clear removes it)")
  return M.show(card)
end

--- Set the plugin up.
---@param opts ImagesNvim.Opts|nil see `images.config.DEFAULTS`
---@return nil
function M.setup(opts)
  local conf = require("images.config").setup(opts)
  require("images.bindings.usrcmds").register(conf)
  require("images.bindings.keymaps").register(conf)
  require("images.bindings.autocmds").register(conf)
  require("images.buffer_view").register(conf)

  -- A badge on unreferenced images in a tree view: one entry at lib.nvim's registry, read by
  -- filetree.nvim's own tree when there is one. Registering scans nothing; `tree = false` leaves it out.
  pcall(function()
    local integration = require("images.integrations.tree")
    if conf.tree == false then
      integration.unregister()
    else
      integration.register(type(conf.tree) == "table" and conf.tree or nil)
    end
  end)

  -- Adopt `display.cell_aspect`, so the draw box sits tightly around the image
  -- rather than around the 0.5 assumption. Configured, not measured — why
  -- measuring is impossible from inside Neovim is explained in images.cell.
  require("images.cell").apply()

  -- Ask the terminal its name (XTVERSION) once the UI is up: the reply
  -- refines the environment heuristic, see images.xtversion. A new answer
  -- drops the memoized capability, so the next draw decides with it.
  -- Keyed, so repeated setup() calls replace the listener rather than stack
  -- it, and switching the probe off removes it.
  local xtversion = require("images.xtversion")
  if conf.display.terminal_probe == false then
    xtversion.on_answer("images.capability", nil)
  else
    xtversion.on_answer("images.capability", function()
      require("images.terminal").reset_capability()
    end)
    if vim.v.vim_did_enter == 1 then
      xtversion.start()
    else
      vim.api.nvim_create_autocmd("UIEnter", {
        group = vim.api.nvim_create_augroup("images.xtversion.start", { clear = true }),
        once = true,
        callback = function()
          xtversion.start()
        end,
      })
    end
  end

  -- A one-off popup (persisted across restarts) on the first `setup()` after
  -- installation: which CLI tools unlock what, and why (docs/install.json).
  -- `:Lib deps show images.nvim` repeats it at any time afterwards.
  -- `conf.deps_popup = false` (right in the setup() spec, config/DEFAULTS.lua)
  -- disables it for this plugin. pcall'd: an older lib.nvim without
  -- lib.nvim.deps must not break setup() over a purely informational popup.
  if conf.deps_popup ~= false then
    local ok_deps, deps = pcall(require, "lib.nvim.deps")
    if ok_deps then deps.show_once("images.nvim") end
  end
end

return M
