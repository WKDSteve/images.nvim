---@module 'images.canvas'
---@brief Block graphics and short texts in one part of a window that belongs to somebody else.
---@description
--- `images.ascii` opens a float for one picture. The zen window, the gallery and the picker's preview have their
--- window already and show the picture in a box inside it, the gallery several at once. A canvas is one such box: it
--- samples a picture with ImageMagick in the background and paints it when the answer is there.
---
--- **What is on screen stays until the new picture is ready.** While a window is dragged to another size every step
--- asks for another sample; the old blocks are not taken away first, so nothing flickers. Only the newest wish
--- counts: while a sample is being made, later wishes replace each other and the last one follows. Asking for what is
--- shown already does nothing.
---
--- Over all canvases at most `MAX_RUNNING` samples are made at a time: a gallery of twenty pictures must not start
--- twenty ImageMagick processes at once.

local M = {}

local blocks = require("images.blocks")

--- Samples made at the same time, over all canvases.
local MAX_RUNNING = 2

---@class Images.Canvas.Wish
---@field path string
---@field box Images.Viewport.Box
---@field sig string
---@field on_done fun(ok: boolean, err: string|nil)

---@class Images.Canvas
---@field buf integer
---@field ns integer
---@field wish Images.Canvas.Wish|nil what is to be shown next
---@field shown string|nil signature of what is painted
---@field busy boolean a sample for this canvas is being made
---@field queued boolean it waits for its turn
local Canvas = {}
Canvas.__index = Canvas

local active = 0
---@type Images.Canvas[]
local queue = {}

--- A canvas in `buf`. `name` tells several in one buffer apart.
---@param buf integer
---@param name string
---@return Images.Canvas
function M.new(buf, name)
  return setmetatable({
    buf = buf,
    ns = vim.api.nvim_create_namespace("images.canvas." .. name),
    busy = false,
    queued = false,
  }, Canvas)
end

--- Everything that decides how the painted cells look.
---@param path string
---@param box Images.Viewport.Box
---@return string
local function signature(path, box)
  local stat = vim.uv.fs_stat(path)
  return table.concat({
    path,
    stat and require("images.cache").version(stat) or "gone",
    box.cols,
    box.rows,
    box.row_off,
    box.col_off,
    blocks.geometry().name,
  }, "\0")
end

--- Paint the sample for `wish`.
---@param self Images.Canvas
---@param wish Images.Canvas.Wish
---@param raw string|nil
---@param err string|nil
---@return nil
local function finish(self, wish, raw, err)
  self.wish = nil
  if not vim.api.nvim_buf_is_valid(self.buf) then return end
  if not raw then return wish.on_done(false, err or "the block graphics failed") end
  local box = wish.box
  M.room(self.buf, box.row_off + box.rows)
  local levels = (require("images.config").get().display.ascii_fallback or {}).levels
  local called, ok, why =
    pcall(blocks.paint, self.buf, self.ns, raw, 1, box.cols, box.rows, levels, { row = box.row_off, col = box.col_off })
  if not (called and ok) then return wish.on_done(false, tostring(called and why or ok)) end
  self.shown = wish.sig
  wish.on_done(true, nil)
end

local pump

---@param self Images.Canvas
---@return nil
local function start(self)
  local wish = self.wish
  if not wish then return end
  self.busy = true
  active = active + 1
  blocks.sample_file(wish.path, wish.box.cols, wish.box.rows, function(raw, err)
    active = active - 1
    self.busy = false
    -- Before the painting: whatever it raises must not stop the others.
    vim.schedule(pump)
    if self.wish == wish then
      finish(self, wish, raw, err)
    elseif self.wish and not self.queued then
      self.queued = true
      queue[#queue + 1] = self
    end
  end)
end

pump = function()
  while active < MAX_RUNNING and #queue > 0 do
    local next_one = table.remove(queue, 1)
    next_one.queued = false
    start(next_one)
  end
end

--- Show `path` in `box`. `on_done` runs once the picture is painted or could not be made; never for a wish a later
--- one, or `clear`, has replaced. A picture sampled before is painted at once.
---@param path string
---@param box Images.Viewport.Box
---@param on_done fun(ok: boolean, err: string|nil)
---@return nil
function Canvas:paint(path, box, on_done)
  local sig = signature(path, box)
  if sig == self.shown then
    self.wish = nil
    return on_done(true, nil)
  end
  local wish = { path = path, box = box, sig = sig, on_done = on_done }
  self.wish = wish
  local known = blocks.sampled(path, box.cols, box.rows)
  if known then return finish(self, wish, known, nil) end
  if self.busy or self.queued then return end
  self.queued = true
  queue[#queue + 1] = self
  pump()
end

--- Take the picture away, and drop a wish still on its way.
---@return nil
function Canvas:clear()
  self.wish, self.shown = nil, nil
  if vim.api.nvim_buf_is_valid(self.buf) then vim.api.nvim_buf_clear_namespace(self.buf, self.ns, 0, -1) end
end

--- Give `buf` at least `rows` lines: a mark needs a line to sit on.
---@param buf integer
---@param rows integer
---@return nil
function M.room(buf, rows)
  local missing = rows - vim.api.nvim_buf_line_count(buf)
  if missing <= 0 then return end
  local lines = {}
  for i = 1, missing do
    lines[i] = ""
  end
  local modifiable = vim.bo[buf].modifiable
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, -1, -1, false, lines)
  vim.bo[buf].modifiable = modifiable
end

--- How many bytes of `text` from byte `from` on fit into `width` cells. One walk over the characters: a document may
--- name an address of any length, and measuring what is left of it again and again took minutes for a long one.
---@param text string printable (`strtrans`)
---@param from integer 1-based byte where a character starts
---@param width integer
---@return integer last the last byte that fits, `from - 1` when nothing does
local function fitting(text, from, width)
  local at, cells = from, 0
  while at <= #text do
    local size = 1
    if text:byte(at) < 0x80 then
      cells = cells + 1
    else
      size = vim.str_utf_end(text, at) + 1
      cells = cells + vim.fn.strdisplaywidth(text:sub(at, at + size - 1))
    end
    if cells > width then break end
    at = at + size
  end
  return at - 1
end

--- `text` cut to `width` cells, with `…` where something is missing.
---@param text string
---@param width integer
---@return string
function M.fit(text, width)
  text = vim.fn.strtrans(text)
  if fitting(text, 1, width) == #text then return text end
  return width > 0 and text:sub(1, fitting(text, 1, width - 1)) .. "…" or ""
end

--- `lines` broken to `width` cells, between words where there are any.
---@param lines string[]
---@param width integer
---@return string[]
function M.wrap(lines, width)
  local out = {}
  for _, line in ipairs(lines) do
    local row = ""
    for word in vim.fn.strtrans(line):gmatch("%S+") do
      local longer = row == "" and word or (row .. " " .. word)
      if fitting(longer, 1, width) == #longer then
        row = longer
      else
        if row ~= "" then out[#out + 1] = row end
        -- an address has no words to break it at
        local from = 1
        while width > 0 do
          local last = fitting(word, from, width)
          -- at least one character, also where it is wider than the window
          if last < from then last = from + vim.str_utf_end(word, from) end
          if last == #word then break end
          out[#out + 1] = word:sub(from, last)
          from = last + 1
        end
        row = word:sub(from)
      end
    end
    out[#out + 1] = row
  end
  return out
end

--- Write `lines` centred into `box`, in place of what `ns` held in `buf`. No buffer text: nothing there is a path or
--- an address another command could pick up.
---@param buf integer
---@param ns integer
---@param box Images.Viewport.Box
---@param lines string[]
---@return nil
function M.text(buf, ns, box, lines)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  M.room(buf, box.row_off + box.rows)
  local rows = M.wrap(lines, box.cols)
  local first = math.max(0, math.floor((box.rows - #rows) / 2))
  for i = 1, math.min(#rows, box.rows) do
    local text = (i == box.rows and i < #rows) and M.fit(rows[i] .. " …", box.cols) or rows[i]
    if text ~= "" then
      vim.api.nvim_buf_set_extmark(buf, ns, box.row_off + first + i - 1, 0, {
        virt_text = { { text, "Comment" } },
        virt_text_pos = "overlay",
        virt_text_win_col = box.col_off + math.floor((box.cols - vim.fn.strdisplaywidth(text)) / 2),
      })
    end
  end
end

--- The cells the picture at `path` takes inside `area`, in its own shape and centred: blocks are sampled for exactly
--- that many cells, no terminal keeps the shape for them.
---@param path string
---@param area Images.Viewport.Box
---@param ask boolean|nil ask ImageMagick, and wait for it, when the file's header does not say (an SVG); its answer is remembered
---@return Images.Viewport.Box box `area` itself without a size
function M.fit_box(path, area, ask)
  local px = require("images.pixels").read(path)
  if not px and ask then px = require("images.info").collect(path) end
  if not (px and px.width and px.height) then return area end
  local box = require("images.viewport").image_box(area.cols, area.rows, 0, { x = 0, y = 0, w = px.width, h = px.height })
  box.row_off, box.col_off = box.row_off + area.row_off, box.col_off + area.col_off
  return box
end

--- Whole pictures only: put the first line of `win` back to the top after somebody scrolled. The blocks are lines of
--- the buffer, so the wheel would push them out of the window.
---@param win integer
---@return nil
function M.unscroll(win)
  if not vim.api.nvim_win_is_valid(win) then return end
  vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    if view.topline ~= 1 or view.leftcol ~= 0 then vim.fn.winrestview({ topline = 1, topfill = 0, leftcol = 0 }) end
  end)
end

return M
