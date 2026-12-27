---@module 'images.convert'
---@brief Everything that reads an image file and writes another one, through
--- ImageMagick: SVG->PNG, image->PDF, redacted copy, crop, resize, optimise,
--- format change.
---@description
--- One module, because every one of these shares the same `magick`
--- dependency, the same argv-plus-async-`vim.system` shape and the same error
--- handling. Splitting them by theme would have produced two modules with one
--- identical error path each.
---
--- Note the name collision that is NOT one: `images.scale` is a different
--- module entirely — pure display arithmetic (cells, aspect ratio, anchors)
--- that never touches a file. `M.resize` below is the one that writes.
--- The user-facing command for it is `:Image scale`, because that is the word
--- people reach for; the internal name stays `resize` so prose about
--- `images.scale` keeps meaning exactly one thing.
---
--- The first three conversions:
---
--- `M.to_png` — WezTerm decodes PNG/JPEG/GIF/WebP itself, but not SVG. Here a
--- conversion is genuinely required rather than merely an improvement —
--- deliberately the only *display* case where `magick` is a prerequisite
--- instead of a bonus (a deliberate guardrail). Results
--- are cached in `stdpath("cache")/images.nvim/svg`, named after source path
--- plus modification time — a changed SVG automatically gets a new PNG rather
--- than showing a stale one.
---
--- `M.to_pdf` — the opposite direction of `pdfport.nvim`'s "PDF page as an
--- image": write an existing image out as a
--- PDF next to its source, e.g. to attach a screenshot to a ticket that
--- expects a PDF. No cache — unlike SVG display this is a one-off, explicit
--- export, not a repeated draw path.
---
--- If `pdfport.nvim` is installed and `can_create("image")` reports an
--- available producer, the export runs through it (asynchronously, losslessly
--- via `img2pdf`, otherwise `magick` — which producer applies is pdfport's
--- own `create_chain` to decide, not this plugin's). Without pdfport the
--- plain `magick` path is the only option, also asynchronous (see `M.to_pdf`). A
--- soft dependency via `pcall`, as everywhere in this repo.
---
--- `M.redact` — paint rectangles (pixel coordinates, see `images.redact.pixel_box`) black
--- and write the result as a new file (motivation: casedesk attachments containing customer data that has
--- to be made unrecognisable before any future handover to an AI). No cache,
--- like `M.to_pdf` — a one-off export, not a draw path.
---
--- And the three added for the "image operations are file operations" theme:
---
--- `M.resize`, `M.optimise`, `M.to_format` — all three write a NEW file next
--- to the source and never touch the original, the same stance `M.redact`
--- takes and for the same reason: the source is a customer's attachment, and
--- an operation that edits it in place is one undo away from losing evidence.
--- Only `M.to_format` can collide with an existing file (`photo.jpg` ->
--- `photo.png` when a `photo.png` is already there); it refuses only the case
--- where target and source are the same file, and otherwise overwrites, like
--- every other write in this plugin.

local M = {}

---@type fun(args: string[], out: string, label: string, on_done: fun(out_path: string|nil, err: string|nil)|nil, accept?: fun(size: integer): boolean)
local run_magick

--- The name a cache entry is written under until it is complete: its own per run, since a second
--- Neovim may be making the same entry. What a killed Neovim leaves behind is swept with the cache.
---@param out string the cache entry, a .png
---@return string
local function unfinished(out)
  return ("%s.tmp-%d-%d.png"):format(out, vim.uv.os_getpid(), vim.uv.hrtime() % 1e9)
end

---@param path string
---@return boolean
function M.is_svg(path)
  return require("images.svg").is_svg(path)
end

---@return string
local function cache_dir()
  local dir = vim.fn.stdpath("cache") .. "/images.nvim/svg"
  require("lib.nvim.fs.mkdirp")(dir)
  require("images.cache").schedule_sweep()
  return dir
end

--- Where the PNG of an SVG lies. sha256 of path+version as the file name: collision-free enough for a cache, and a
--- changed SVG automatically gets a new key.
---@param path string
---@param stat uv.fs_stat.result
---@return string
local function cache_entry(path, stat)
  return cache_dir() .. "/" .. vim.fn.sha256(path .. ":" .. require("images.cache").version(stat)) .. ".png"
end

--- One picture for the cache, made from one file.
---@class Images.Convert.Task
---@field key string the same for whoever asks for the same picture
---@field path string the file it is made from
---@field entry fun(stat: uv.fs_stat.result): string where the picture made from that version of the file lies
---@field argv fun(input: string, tmp: string): string[]
---@field doing string for messages: "conversion failed"
---@field no_magick string the message without ImageMagick

--- An SVG as PNG. `-background none`: a transparent background rather than a guessed white/black that would look wrong
--- on a coloured terminal background.
---@param path string
---@return Images.Convert.Task
local function svg_task(path)
  return {
    key = "svg:" .. path,
    path = path,
    entry = function(stat)
      return cache_entry(path, stat)
    end,
    argv = function(input, tmp)
      return { "magick", input, "-background", "none", tmp }
    end,
    doing = "conversion",
    no_magick = "SVG requires ImageMagick (`magick` not found)",
  }
end

--- Which version of a file a shrunk copy was made from. A picture of the caches `svg` and `pdf` never changes under its
--- name, but its modification time does: it is that of the last use (`images.cache.touch`).
---@param path string
---@param stat uv.fs_stat.result
---@return string
local function version_of(path, stat)
  local cache = require("images.cache")
  for _, name in ipairs({ "svg", "pdf" }) do
    if vim.startswith(path, ("%s/%s/"):format(cache.root(), name)) then return tostring(stat.size) end
  end
  return cache.version(stat)
end

--- A picture that fits in `px` on its longer side, as PNG. The first frame only (`[0]`); one already smaller than `px`
--- keeps its size (`>`), it is only re-encoded.
---@param path string
---@param px integer
---@return Images.Convert.Task
local function shrink_task(path, px)
  return {
    key = ("shrink:%d:%s"):format(px, path),
    path = path,
    entry = function(stat)
      local dir = require("images.cache").root() .. "/shrunk"
      require("lib.nvim.fs.mkdirp")(dir)
      require("images.cache").schedule_sweep()
      return ("%s/%s.png"):format(dir, vim.fn.sha256(("%s:%s:%d"):format(path, version_of(path, stat), px)))
    end,
    argv = function(input, tmp)
      return { "magick", input .. "[0]", "-resize", ("%dx%d>"):format(px, px), tmp }
    end,
    doing = "shrinking",
    no_magick = "shrinking needs ImageMagick (`magick` not found)",
  }
end

--- The picture made from this version of the file before, if it is still there.
---@param task Images.Convert.Task
---@return string|nil png_path
local function made(task)
  local stat = vim.uv.fs_stat(task.path)
  local out = stat and task.entry(stat)
  return out and vim.uv.fs_stat(out) and out or nil
end

--- The PNG made from this version of an SVG before, if it is still there.
---@param path string absolute path to a .svg file
---@return string|nil png_path
function M.converted(path)
  return made(svg_task(path))
end

--- The copy `shrink` made from this version of a picture before, if it is still there.
---@param path string absolute path of the original
---@param px integer longer side, in pixels
---@return string|nil png_path
function M.shrunk(path, px)
  return made(shrink_task(path, px))
end

--- What there is to do for a task: nothing when the picture is in the cache. Whether ImageMagick may be given the file is
--- decided here (`images.source`), so the process has to start in the same tick.
---@param task Images.Convert.Task
---@return string|nil out the cache entry, nil when there will be none
---@return string|nil input what to hand to ImageMagick; nil together with `out` when the entry is there
---@return string|nil err
local function begin(task)
  if not require("images.proc").has_magick() then return nil, nil, task.no_magick end

  local stat = vim.uv.fs_stat(task.path)
  if not stat then return nil, nil, "file not found: " .. task.path end

  local out = task.entry(stat)
  if vim.uv.fs_stat(out) then
    require("images.cache").touch(out)
    return out
  end

  local input, why = require("images.source").input(task.path)
  if not input then return nil, nil, why end
  return out, input
end

--- Make the finished picture at `tmp` the cache entry `out`, or say why there is none.
---@param task Images.Convert.Task
---@param tmp string
---@param out string
---@param result vim.SystemCompleted
---@param timed_out boolean
---@return string|nil png_path
---@return string|nil err
local function store(task, tmp, out, result, timed_out)
  local err
  if timed_out then
    err = task.doing .. " timed out (process.timeout_ms)"
  elseif result.code ~= 0 then
    err = ("%s failed: %s"):format(task.doing, require("images.proc").reason(result.stderr))
  elseif not vim.uv.fs_stat(tmp) then
    err = task.doing .. " produced no file"
  elseif not vim.uv.fs_rename(tmp, out) then
    err = task.doing .. " failed: could not store the picture"
  end
  if not err then return out end
  pcall(vim.uv.fs_unlink, tmp)
  return nil, err
end

--- Do a task now. Holds the editor until it is done.
---@param task Images.Convert.Task
---@return string|nil png_path
---@return string|nil err
local function do_now(task)
  local out, input, err = begin(task)
  if not (out and input) then return out, err end
  -- Into a temp name first: an entry that exists is served for good, so it must
  -- not appear before it is complete.
  local tmp = unfinished(out)
  return store(task, tmp, out, require("images.proc").sync(task.argv(input, tmp), { text = true }))
end

--- Convert SVG to PNG, cached by source path plus modification time. Holds the editor until it is done: for a caller
--- that needs the file at once. Whoever shows a picture goes through `images.drawable`.
--- What is in the cache is served as it is, also for an SVG that would not be converted unasked today: it is a PNG, and
--- showing it looks at nothing else.
---@param path string absolute path to a .svg file
---@return string|nil png_path
---@return string|nil err
function M.to_png(path)
  return do_now(svg_task(path))
end

--- A copy of `path` that fits in `px` on its longer side, as PNG, cached by path, mtime and `px`. For the draw
--- path: a photo above `display.max_file_mb` is sent to the terminal as a reduced copy instead of whole. Holds the
--- editor like `to_png`.
---@param path string absolute path of the original
---@param px integer longer side, in pixels
---@return string|nil png_path
---@return string|nil err
function M.shrink(path, px)
  return do_now(shrink_task(path, px))
end

--- How many pictures are made at the same time, converted or shrunk: a gallery is not to start a process for each.
M.MAX_RUNNING = 2
--- How long a conversion nobody waits for any more goes on (ms): a view that draws again gives up its wait and asks anew.
M.LINGER_MS = 200
--- How often a file that changes while it is converted is begun again.
M.TRIES = 3

---@class Images.Convert.Handle
---@field cancel fun() no longer wait: `on_done` is not called any more

---@class Images.Convert.Job
---@field task Images.Convert.Task
---@field waiters { on_done: fun(png: string|nil, err: string|nil) }[]
---@field tries integer
---@field stopped boolean
---@field tmp string|nil the unfinished picture
---@field proc vim.SystemObj|nil

--- What runs or waits for its turn, by `Images.Convert.Task.key`. A second call for the same one waits for the first.
---@type table<string, Images.Convert.Job>
local jobs = {}
---@type Images.Convert.Job[]
local queue = {}
local running = 0

---@param job Images.Convert.Job
---@param png string|nil
---@param err string|nil
---@return nil
local function answer(job, png, err)
  if jobs[job.task.key] == job then jobs[job.task.key] = nil end
  local waiters, raised = job.waiters, nil
  job.waiters = {}
  for _, waiter in ipairs(waiters) do
    local ok, why = pcall(waiter.on_done, png, err)
    if not ok then raised = raised or why end
  end
  -- later, so that the conversions behind this one still get their turn
  if raised then vim.schedule(function()
    error(raised, 0)
  end) end
end

--- End `job` through its own handle and leave nothing of it.
---@param job Images.Convert.Job
---@param at_exit boolean|nil nothing runs any more when the process has gone: wait for that
---@return nil
local function stop(job, at_exit)
  job.stopped = true
  if jobs[job.task.key] == job then jobs[job.task.key] = nil end
  local proc = job.proc
  if proc then pcall(proc.kill, proc, 9) end
  -- until then it may write, and Windows does not delete a file it holds
  if proc and at_exit then pcall(proc.wait, proc, 500) end
  if job.tmp then pcall(vim.uv.fs_unlink, job.tmp) end
end

local next_job

---@param job Images.Convert.Job
---@return nil
local function run(job)
  local task = job.task
  local out, input, err = begin(task)
  if not (out and input) then return answer(job, out, err) end
  running = running + 1
  local tmp = unfinished(out)
  job.tmp = tmp
  job.proc = require("images.proc").async(task.argv(input, tmp), { text = true }, function(result)
    vim.schedule(function()
      running = running - 1
      job.proc = nil
      if job.stopped then
        pcall(vim.uv.fs_unlink, tmp)
        return next_job()
      end
      -- Only the version that was looked at above counts: what was written since is looked at anew.
      local stat = vim.uv.fs_stat(task.path)
      if not stat or task.entry(stat) ~= out then
        pcall(vim.uv.fs_unlink, tmp)
        job.tries = job.tries + 1
        if job.tries < M.TRIES then
          table.insert(queue, 1, job)
        else
          vim.schedule(next_job)
          return answer(job, nil, "the file changes while it is converted")
        end
        return next_job()
      end
      vim.schedule(next_job)
      answer(job, store(task, tmp, out, result, result.code == 124))
    end)
  end)
end

function next_job()
  while running < M.MAX_RUNNING and queue[1] do
    local job = table.remove(queue, 1)
    if not job.stopped then run(job) end
  end
end

--- A conversion still running when Neovim ends would go on and leave its unfinished file in the cache.
local exit_armed = false
local function arm_exit()
  if exit_armed then return end
  exit_armed = true
  local autocmd = require("lib.nvim.bindings.autocmd")
  autocmd.create("VimLeavePre", function()
    for _, job in pairs(jobs) do
      stop(job, true)
    end
  end, {
    group = autocmd.group("images.convert", true),
    desc = "images.convert: stop running conversions at exit",
  })
end

--- Do a task without holding the editor. `on_done` runs on the main loop, once, never before this returns.
---@param task Images.Convert.Task
---@param on_done fun(png: string|nil, err: string|nil)
---@return Images.Convert.Handle
local function do_later(task, on_done)
  local waiter = { on_done = on_done }
  local key = task.key
  local job = jobs[key]
  if job then
    job.waiters[#job.waiters + 1] = waiter
  else
    job = { task = task, waiters = { waiter }, tries = 0, stopped = false }
    jobs[key] = job
    queue[#queue + 1] = job
    arm_exit()
    vim.schedule(next_job)
  end
  return {
    cancel = function()
      for i, each in ipairs(job.waiters) do
        if each == waiter then table.remove(job.waiters, i) end
      end
      if #job.waiters > 0 or jobs[key] ~= job then return end
      vim.defer_fn(function()
        if #job.waiters == 0 and jobs[key] == job then stop(job) end
      end, M.LINGER_MS)
    end,
  }
end

--- `to_png` without holding the editor.
---@param path string absolute path to a .svg file
---@param on_done fun(png: string|nil, err: string|nil) runs on the main loop, once, never before this returns
---@return Images.Convert.Handle
function M.to_png_async(path, on_done)
  return do_later(svg_task(path), on_done)
end

--- `shrink` without holding the editor.
---@param path string absolute path of the original
---@param px integer longer side, in pixels
---@param on_done fun(png: string|nil, err: string|nil) runs on the main loop, once, never before this returns
---@return Images.Convert.Handle
function M.shrink_async(path, px, on_done)
  return do_later(shrink_task(path, px), on_done)
end

--- pdfport.nvim, when it can make a PDF of images.
---@return table|nil
function M.pdfport()
  local ok, pdfport = pcall(require, "pdfport")
  return ok and type(pdfport.can_create) == "function" and pdfport.can_create("image") and pdfport or nil
end

--- The target of a multi-page export without `out`: `<first stem>-<N>pages.pdf` next to the first image.
---@param paths string[] at least one
---@return string
function M.multi_path(paths)
  return vim.fn.fnamemodify(paths[1], ":r") .. ("-%dpages.pdf"):format(#paths)
end

--- Several images into ONE multi-page PDF, in the order given. The target is `out`, or `multi_path(paths)`;
--- an existing file is overwritten, the question before that is the caller's. Through pdfport.nvim when it
--- can create from images (it takes the list as it is), otherwise `magick a.png b.png out.pdf`. Asynchronous on both
--- paths: `on_done` is the only way to the result.
---@param paths string[] image files, in page order (at least one)
---@param out string|nil target PDF
---@param on_done fun(ok: boolean, out_path_or_err: string)|nil
---@return string|nil err  set only when it fails before starting
function M.to_pdf_multi(paths, out, on_done)
  local function fail(err)
    if on_done then on_done(false, err) end
    return err
  end
  if type(paths) ~= "table" or #paths == 0 then return fail("no images to export") end
  -- the target is overwritten: a picture or a document named by mistake must not become the PDF
  if out and not out:lower():match("%.pdf$") then return fail("the target of an export must end in .pdf: " .. out) end
  for _, p in ipairs(paths) do
    if not vim.uv.fs_stat(p) then return fail("file not found: " .. p) end
  end
  out = out or M.multi_path(paths)

  local inputs = {}
  for i, p in ipairs(paths) do
    local input, why = require("images.source").to_write(p)
    if not input then return fail(("%s: %s"):format(p, why)) end
    inputs[i] = input
  end

  local pdfport = M.pdfport()
  if pdfport then
    pdfport.create({
      inputs = paths,
      from = "image",
      output = out,
      on_conflict = "overwrite",
      __callback = function(result)
        if not on_done then return end
        if result.status == "ok" then
          on_done(true, result.path or out)
        else
          on_done(false, result.error and require("images.proc").reason(result.error) or "export failed (pdfport)")
        end
      end,
    })
    return nil
  end

  if not require("images.proc").has_magick() then return fail("PDF export requires ImageMagick (`magick` not found)") end
  local argv = { "magick" }
  vim.list_extend(argv, inputs)
  argv[#argv + 1] = "-auto-orient"
  argv[#argv + 1] = out
  run_magick(argv, out, "export", function(written, err)
    if on_done then on_done(written ~= nil, written or err or "export failed") end
  end)
  return nil
end

--- Export an image as a PDF next to the source file, on the same stem
--- ("image.png" -> "image.pdf"). This function overwrites an existing target;
--- the question before that is the caller's (`images.export`, `images.convert`).
---
--- `on_done` is the only way to learn the result: both paths — pdfport and
--- magick alike — call it asynchronously once the conversion finishes. The
--- return values are therefore always nil, and set only for the cases that
--- fail before starting at all (no magick, file not found).
---@param path string absolute path to an image file
---@param on_done fun(ok: boolean, out_path_or_err: string)|nil
---@return nil  always nil -- there is no synchronous success path any more
---@return string|nil err  set only when the export fails before starting
---                        (no magick, file not found)
function M.to_pdf(path, on_done)
  local input, why = require("images.source").to_write(path)
  if not input then
    if on_done then on_done(false, tostring(why)) end
    return nil, why
  end

  local pdfport = M.pdfport()
  if pdfport then
    pdfport.create({
      inputs = { path },
      from = "image",
      __callback = function(result)
        if not on_done then return end
        if result.status == "ok" then
          on_done(true, result.path)
        else
          on_done(false, result.error and require("images.proc").reason(result.error) or "export failed (pdfport)")
        end
      end,
    })
    return nil, nil
  end

  if not require("images.proc").has_magick() then
    local err = "PDF export requires ImageMagick (`magick` not found)"
    if on_done then on_done(false, err) end
    return nil, err
  end

  local stat = vim.uv.fs_stat(path)
  if not stat then
    local err = "file not found: " .. path
    if on_done then on_done(false, err) end
    return nil, err
  end

  local out = vim.fn.fnamemodify(path, ":r") .. ".pdf"

  -- Asynchronous, exactly like the pdfport branch above: `on_done` is the route
  -- to the result in *both* paths. Through a temp file (`run_magick`): a failed
  -- export leaves an existing PDF as it was.
  run_magick({ "magick", input, "-auto-orient", out }, out, "export", function(written, err)
    if on_done then on_done(written ~= nil, written or err or "export failed") end
  end)

  return nil, nil
end

--- Paint rectangles black and write the result as a new file next to the
--- source ("image.png" -> "image.redacted.png"); the original stays untouched.
--- An existing target file is overwritten — the same stance as `M.to_pdf`.
---
--- Metadata (EXIF, text chunks, embedded thumbnails) is stripped: see the
--- comment at the `-strip` below.
---
--- `on_done` is the route to the result: `magick` used to run here through
--- `vim.system(...):wait()`, blocking the UI thread for the whole conversion.
--- With several boxes on a large screenshot that is seconds — and redaction
--- mode is exactly the situation where you want to carry straight on
--- afterwards.
---@param path string absolute path to an image file
---@param boxes { x1: integer, y1: integer, x2: integer, y2: integer }[] inclusive pixel rectangles, see `images.redact.pixel_box`
---@param on_done fun(out_path: string|nil, err: string|nil)|nil
---@param out string|nil where to write instead (`:Image redact`'s preview goes to the cache)
---@return nil
function M.redact(path, boxes, on_done, out)
  local function done(out_path, err)
    if on_done then on_done(out_path, err) end
  end

  if not require("images.proc").has_magick() then return done(nil, "redaction requires ImageMagick (`magick` not found)") end
  if not boxes or #boxes == 0 then return done(nil, "no box given to redact") end

  local stat = vim.uv.fs_stat(path)
  if not stat then return done(nil, "file not found: " .. path) end
  local input, why = require("images.source").to_write(path)
  if not input then return done(nil, why) end

  local preview = out ~= nil
  if not out then
    local ext = vim.fn.fnamemodify(path, ":e")
    out = vim.fn.fnamemodify(path, ":r") .. ".redacted." .. (ext ~= "" and ext or "png")
  end

  -- `-strip`: the pixels are painted over, but the source's metadata is not --
  -- a JPEG's EXIF thumbnail and a PNG's text chunks (a screenshot tool's
  -- window title) still carry the unredacted content. Measured with
  -- ImageMagick 7.1: without it both survive into the result.
  -- `-coalesce`: in an optimised animated GIF every frame after the first is
  -- a sub-image at an offset, and `-draw` uses the frame's own coordinates --
  -- the box landed beside the area on every later frame and left it readable
  -- (measured, ImageMagick 7.1.2). Coalesced, each frame is the full canvas.
  -- A no-op for a single-frame image.
  local args = { "magick", input, "-coalesce", "-fill", "black" }
  for _, box in ipairs(boxes) do
    table.insert(args, "-draw")
    table.insert(args, ("rectangle %d,%d %d,%d"):format(box.x1, box.y1, box.x2, box.y2))
  end
  -- The boxes are pixels of the file as it is stored, so the photo is turned
  -- upright after them, and before `-strip` takes the tag that says how. Not the
  -- preview: more boxes are marked on it, in the same pixels.
  if not preview then table.insert(args, "-auto-orient") end
  table.insert(args, "-strip")
  table.insert(args, out)

  run_magick(args, out, "redaction", on_done)
end

-- ── Image operations as file operations ─────────────────────────────────────

--- Shared preflight for `M.resize`/`M.optimise`/`M.to_format`: ImageMagick
--- present, source readable. Three copies of these six lines was the
--- alternative.
---@param path string
---@return string|nil input what `magick` is given to read
---@return string|nil err
local function precheck(path)
  if not require("images.proc").has_magick() then return nil, "this needs ImageMagick (`magick` not found)" end
  if not vim.uv.fs_stat(path) then return nil, "file not found: " .. path end
  return require("images.source").to_write(path)
end

--- A sibling path of `out` for `magick` to write to first: same directory, so
--- the final rename never crosses a filesystem, and the same extension, since
--- `magick` picks the output format from it.
---@param out string
---@return string
local function temp_sibling(out)
  local ext = vim.fn.fnamemodify(out, ":e")
  local stem = vim.fn.fnamemodify(out, ":r")
  return ("%s.imgnvim-%d-%d%s"):format(stem, vim.uv.os_getpid(), vim.uv.hrtime() % 1e9, ext ~= "" and ("." .. ext) or "")
end

--- Remove `tmp` and the numbered files `magick` writes instead of it when the
--- source has several frames or pages (`name-0.png`, `name-1.png`, …), so a
--- failed or file-less run leaves no `*.imgnvim-*` litter next to the source.
---@param tmp string a path from `temp_sibling`
---@return nil
local function discard_temp(tmp)
  pcall(vim.uv.fs_unlink, tmp)
  local dir = vim.fs.dirname(tmp)
  local stem = vim.fn.fnamemodify(tmp, ":t:r")
  local ext = vim.fn.fnamemodify(tmp, ":e")
  local handle = vim.uv.fs_scandir(dir)
  if not handle then return end
  while true do
    local name = vim.uv.fs_scandir_next(handle)
    if not name then break end
    if vim.startswith(name, stem .. "-") and (ext == "" or vim.endswith(name, "." .. ext)) then
      pcall(vim.uv.fs_unlink, dir .. "/" .. name)
    end
  end
end

--- Run `magick` and report the resulting file, or why there is none.
---
--- `magick` writes to a temp sibling of `out`, which replaces `out` only
--- after a successful run. A failed run therefore never touches a file that
--- already sat at `out` (`photo.jpg` -> `photo.png` with a `photo.png` that is
--- somebody's original); a successful one still overwrites, like every other
--- write in this plugin.
---@param args string[] full argv, `magick` included; the last element is `out`
---@param out string expected output path
---@param label string verb for the error message ("resize", "optimise", …)
---@param on_done fun(out_path: string|nil, err: string|nil)|nil
---@param accept? fun(size: integer): boolean  asked with the size of the finished temp file; `false` discards it and `out` stays as it was (`on_done(nil, nil)`)
---@return nil
function run_magick(args, out, label, on_done, accept)
  local tmp = temp_sibling(out)
  local argv = vim.deepcopy(args)
  argv[#argv] = tmp
  require("images.proc").async(argv, { text = true }, function(result)
    -- vim.system callbacks run outside the main loop; callers notify.
    vim.schedule(function()
      if result.code ~= 0 or not vim.uv.fs_stat(tmp) then
        discard_temp(tmp)
        if not on_done then return end
        if result.code ~= 0 then return on_done(nil, label .. " failed: " .. require("images.proc").reason(result.stderr)) end
        return on_done(nil, label .. " produced no file")
      end
      local tmp_stat = vim.uv.fs_stat(tmp)
      if accept and not accept(tmp_stat and tmp_stat.size or 0) then
        discard_temp(tmp)
        if on_done then on_done(nil, nil) end
        return
      end
      local moved, move_err = require("images.file_replace").move(tmp, out)
      if not moved then
        discard_temp(tmp)
        if on_done then on_done(nil, label .. " failed: " .. tostring(move_err)) end
        return
      end
      if on_done then on_done(out, nil) end
    end)
  end)
end

--- Whether `spec` is a geometry ImageMagick's `-resize` understands.
---
--- Validated here rather than left to `magick`, because `magick` accepts a
--- surprising amount of nonsense silently: an unparseable geometry is treated
--- as "no geometry at all" and the image comes back at its original size, with
--- exit code 0. A typo would then produce a `.scaled.` copy that is not
--- scaled, which is worse than an error.
---@param spec string|nil whatever the user typed; anything that is not a geometry is `false`
---@return boolean
function M.valid_geometry(spec)
  if type(spec) ~= "string" or spec == "" then return false end
  return spec:match("^%d+%%$") ~= nil -- 50%
    or spec:match("^%d+x%d+!?$") ~= nil -- 800x600, 800x600! (force, ignores aspect)
    or spec:match("^%d+x$") ~= nil -- 800x   (width, height follows)
    or spec:match("^x%d+$") ~= nil -- x600   (height, width follows)
    or spec:match("^%d+$") ~= nil -- 800    (fits inside 800x800, magick's own reading)
end

--- Whether `spec` is a crop geometry ImageMagick will act on.
---
--- Separate from `M.valid_geometry`, which answers for `-resize`: the two
--- accept different shapes, and a resize geometry handed to `-crop` is not a
--- smaller mistake than an unparseable one. Only the explicit
--- `WIDTHxHEIGHT+X+Y` form is accepted -- magick also reads `WxH` alone (a
--- tiling operation that yields *many* images) and bare offsets, and neither
--- is what a caller asking for "this rectangle" means.
---@param spec string|nil
---@return boolean
function M.valid_crop(spec)
  if type(spec) ~= "string" or spec == "" then return false end
  return spec:match("^%d+x%d+[+-]%d+[+-]%d+$") ~= nil
end

--- Write the rectangle `spec` of `path` to `out`.
---
--- **The caller names the destination, and that is the difference from
--- `M.resize`/`M.optimise`/`M.to_format`.** Those three are user-facing
--- exports and write next to the source on purpose. A crop is asked for by a
--- *draw path* -- something that wants a detail on screen now and will throw
--- it away later -- so the file belongs wherever that caller sweeps, the same
--- stance `M.to_png` takes with its SVG cache. Writing `photo.cropped.png`
--- next to a customer's attachment on every keypress would be litter.
---
--- `+repage` is not optional: without it the crop keeps the source's canvas
--- offset, and everything downstream (a draw, a further resize) places the
--- result against a virtual canvas the size of the original rather than
--- against its own pixels.
---
--- `opts.fit` is an optional `-resize` geometry applied *after* the crop, in
--- the same process. That is the whole reason it exists here rather than as a
--- second call: two `magick` invocations cost two process starts, measured at
--- ~71 ms each on Windows, for an operation whose total is ~250 ms.
---
--- `opts.first_frame` reads only the first frame (`path[0]`). An animation --
--- a GIF, an animated WebP -- otherwise comes out as `out-0.png`, `out-1.png`
--- ... and nothing under `out`, which is "crop produced no file" for a
--- caller that wanted one picture.
---@param path string absolute path to an image file
---@param spec string crop geometry `WIDTHxHEIGHT+X+Y`, validated first
---@param out string absolute destination path
---@param opts { fit?: string, first_frame?: boolean }|nil `fit` is a `-resize` geometry applied after the crop
---@param on_done fun(out_path: string|nil, err: string|nil)|nil
---@return nil
function M.crop(path, spec, out, opts, on_done)
  opts = opts or {}
  local function done(out_path, err)
    if on_done then on_done(out_path, err) end
  end

  if not M.valid_crop(spec) then return done(nil, ("not a rectangle: %q -- try 800x600+10+20"):format(tostring(spec))) end
  if opts.fit ~= nil and not M.valid_geometry(opts.fit) then return done(nil, ("not a size: %q"):format(tostring(opts.fit))) end
  if type(out) ~= "string" or out == "" then return done(nil, "no destination given") end

  if not require("images.proc").has_magick() then return done(nil, "this needs ImageMagick (`magick` not found)") end
  if not vim.uv.fs_stat(path) then return done(nil, "file not found: " .. path) end

  local input, why = require("images.source").input(path)
  if not input then return done(nil, why) end

  vim.fn.mkdir(vim.fs.dirname(out), "p")

  local args = { "magick", opts.first_frame and (input .. "[0]") or input, "-crop", spec, "+repage" }
  if opts.fit then
    args[#args + 1] = "-resize"
    args[#args + 1] = opts.fit
  end
  args[#args + 1] = out

  run_magick(args, out, "crop", on_done)
end

--- Formats `M.to_format` accepts as a target.
---
--- Derived from the configured `extensions` rather than hardcoded, so a user
--- who adds a format to display also gets it here — minus `svg`, because
--- "convert a raster image to SVG" produces an SVG wrapper around the same
--- pixels rather than anything vector, and plus `pdf`, which is the one target
--- this plugin already knew how to write.
---@return string[]
function M.target_formats()
  local out = { "pdf" }
  -- A wrong-shaped `extensions` (e.g. `"png"`, a plausible typo for the list)
  -- would otherwise reach `ipairs` as-is and throw ("bad argument #1 to
  -- 'ipairs' (table expected, got string)", reproduced) -- and this runs
  -- during `setup()` itself (via bindings/usrcmds.lua's `:Image convert`
  -- enum), so a bad config crashes plugin startup. Degrade to the default
  -- list instead (ERR-22). Mirrors `config.DEFAULTS.extensions`.
  local extensions = require("images.config").get().extensions
  if type(extensions) ~= "table" then extensions = { "png", "jpg", "jpeg", "gif", "webp", "bmp", "svg" } end
  for _, ext in ipairs(extensions) do
    if ext:lower() ~= "svg" then out[#out + 1] = ext:lower() end
  end
  table.sort(out)
  return out
end

--- Where a copy of `path` goes: "photo.png" -> "photo.<kind>.png", or with `format` "photo.<format>".
---@param path string
---@param kind string|nil "scaled" or "optimised"; nil with a `format`
---@param format string|nil target extension without the dot
---@return string
function M.copy_path(path, kind, format)
  local stem = vim.fn.fnamemodify(path, ":r")
  if format then return stem .. "." .. (format:lower():gsub("^%.", "")) end
  local ext = vim.fn.fnamemodify(path, ":e")
  if kind == "optimised" then ext = ext:lower() end
  return ("%s.%s.%s"):format(stem, kind, ext ~= "" and ext or "png")
end

--- Write a resized copy next to the source ("photo.png" -> "photo.scaled.png").
---
--- `spec` is an ImageMagick geometry, validated by `M.valid_geometry` first.
--- An existing target is overwritten, so scaling the same source twice keeps
--- one result rather than accumulating `.scaled.scaled.` chains.
---@param path string absolute path to an image file
---@param spec string geometry: "50%", "800x600", "800x", "x600", "800x600!" or "800"
---@param on_done fun(out_path: string|nil, err: string|nil)|nil
---@return nil
function M.resize(path, spec, on_done)
  local function done(out_path, err)
    if on_done then on_done(out_path, err) end
  end

  if not M.valid_geometry(spec) then
    return done(nil, ("not a size: %q — try 50%%, 800x600, 800x, x600 or 800x600!"):format(tostring(spec)))
  end

  local input, err = precheck(path)
  if not input then return done(nil, err) end

  local ext = vim.fn.fnamemodify(path, ":e")
  local out = M.copy_path(path, "scaled")

  local args = { "magick", input, "-resize", spec, out }
  if ext:lower() == "gif" or ext:lower() == "webp" then
    -- In an optimised animation a later frame is a small sub-image at an offset;
    -- resized for itself it gets the wrong size or place. Whole frames instead,
    -- made small again afterwards.
    args = { "magick", input, "-coalesce", "-resize", spec, "-layers", "optimize", out }
  end
  run_magick(args, out, "resize", on_done)
end

--- Write a smaller copy next to the source ("photo.png" -> "photo.optimised.png").
---
--- Two things happen: metadata is stripped (`-strip` — camera EXIF, colour
--- profiles, and on a screenshot the window title, which is the one nobody
--- thinks about before attaching it to a ticket), and PNG gets ImageMagick's
--- highest compression level. Pixel-lossless for PNG. JPEG is re-encoded
--- whatever happens, since there is no way to strip a JPEG's metadata through
--- `magick` without decoding it; without `quality` ImageMagick carries the
--- source's own quality setting over, which keeps that re-encode as close to a
--- no-op as the format allows.
---
--- **A result that is not smaller is deleted rather than kept.** `optimise`
--- is asked for by someone who wants a smaller file; handing them a larger one
--- and calling it success would be a lie, and leaving it on disk next to the
--- original is clutter they then have to clean up. The callback reports both
--- sizes either way.
---@param path string absolute path to an image file
---@param opts { quality?: integer }|nil  quality 1-100 for lossy formats; omitted = keep the source's
---@param on_done fun(out_path: string|nil, err: string|nil, before: integer|nil, after: integer|nil)|nil
---@return nil
function M.optimise(path, opts, on_done)
  opts = opts or {}

  local function done(out_path, err, before, after)
    if on_done then on_done(out_path, err, before, after) end
  end

  if opts.quality ~= nil then
    local q = tonumber(opts.quality)
    if not q or q < 1 or q > 100 then
      return done(nil, ("quality must be between 1 and 100, got %q"):format(tostring(opts.quality)))
    end
  end

  local input, err = precheck(path)
  if not input then return done(nil, err) end

  local stat = vim.uv.fs_stat(path)
  local before = stat and stat.size or 0

  local ext = vim.fn.fnamemodify(path, ":e"):lower()
  local out = M.copy_path(path, "optimised")

  -- `-auto-orient` first: `-strip` also removes the EXIF tag that says how a
  -- phone photo is to be turned, and the copy would lie on its side.
  local args = { "magick", input, "-auto-orient", "-strip" }
  if ext == "png" then
    -- The one format-specific setting worth carrying: PNG's compression level
    -- is lossless by definition, so turning it to maximum costs nothing but
    -- CPU. Everything else gets `-strip` alone.
    args[#args + 1] = "-define"
    args[#args + 1] = "png:compression-level=9"
  end
  if opts.quality then
    args[#args + 1] = "-quality"
    args[#args + 1] = tostring(opts.quality)
  end
  args[#args + 1] = out

  -- `accept` runs before the temp file replaces anything: a result that is not
  -- smaller must not overwrite an earlier `.optimised.` file either.
  local after = 0
  run_magick(args, out, "optimise", function(out_path, run_err)
    if run_err then return done(nil, run_err, before, nil) end
    done(out_path, nil, before, after)
  end, function(size)
    after = size
    return size < before
  end)
end

--- Formats without transparency: a see-through pixel would come out black.
local OPAQUE = { jpg = true, jpeg = true, bmp = true }

--- Write the PNG `src` as a new temporary file in `format`; the caller moves it to where it belongs.
---@param src string
---@param format string extension without the dot, lower case
---@param on_done fun(out_path: string|nil, err: string|nil)
---@return nil
function M.png_to_temp(src, format, on_done)
  local input, err = precheck(src)
  if not input then return on_done(nil, err) end
  local out = vim.fn.tempname() .. "." .. format
  local args = { "magick", input }
  if OPAQUE[format] then vim.list_extend(args, { "-background", "white", "-alpha", "remove", "-alpha", "off" }) end
  args[#args + 1] = out
  run_magick(args, out, "conversion to " .. format, function(path, run_err)
    if not path then return on_done(nil, run_err) end
    -- for an extension it does not know, ImageMagick writes the format it read, with exit code 0
    local fd = io.open(path, "rb")
    local head = fd and fd:read(8) or ""
    if fd then fd:close() end
    if head == "" or head == "\137PNG\r\n\26\n" then
      pcall(vim.uv.fs_unlink, path)
      return on_done(nil, "ImageMagick cannot write ." .. format)
    end
    on_done(path, nil)
  end)
end

--- Write a copy in a different format, on the same stem ("photo.jpg" ->
--- "photo.png").
---
--- `pdf` is routed through `M.to_pdf` rather than reimplemented: that path
--- already prefers `pdfport.nvim`'s lossless `img2pdf` when it is installed,
--- and having two ways to make a PDF that behave differently would be exactly
--- the kind of drift this plugin's docs keep warning about.
---@param path string absolute path to an image file
---@param format string target extension without the dot, see `M.target_formats`
---@param on_done fun(out_path: string|nil, err: string|nil)|nil
---@return nil
function M.to_format(path, format, on_done)
  local function done(out_path, err)
    if on_done then on_done(out_path, err) end
  end

  if type(format) ~= "string" or format == "" then return done(nil, "no target format given") end
  format = format:lower():gsub("^%.", "")

  if format == "pdf" then
    return M.to_pdf(path, function(ok_pdf, out_or_err)
      if ok_pdf then
        done(out_or_err, nil)
      else
        done(nil, out_or_err)
      end
    end)
  end

  local input, err = precheck(path)
  if not input then return done(nil, err) end

  local out = M.copy_path(path, nil, format)
  -- Same file, spelled two ways ("photo.PNG" asked to become "png"): magick
  -- would happily read and rewrite it, which is an in-place edit of the
  -- source — the one thing none of these operations does.
  if require("images.resolve").normalize_path(out):lower() == require("images.resolve").normalize_path(path):lower() then
    return done(nil, ("%s is already %s"):format(vim.fn.fnamemodify(path, ":t"), format))
  end

  -- Not every format can carry the EXIF orientation of a photo, so the pixels are turned.
  run_magick({ "magick", input, "-auto-orient", out }, out, "conversion", on_done)
end

return M
