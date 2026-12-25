---@module 'images.board'
---@brief The gallery as a window: for pictures from the net and for block graphics.
---@description
--- `:Image gallery` puts pictures straight on the terminal, over the text, until the cursor moves. That needs a
--- terminal that draws, and files. With a picture from the net among them, or in a terminal without pictures,
--- `images.gallery` hands over to this window: the same grid (`images.gallery.layout`), each tile with its name
--- below it, and keys to choose one. Where block graphics stand in, the title says so, and why.
---
--- A tile for a picture from the net is its address until `<CR>` on it asks for the picture: opening the gallery,
--- moving through it and resizing it send no request; `a` asks for all of them. Closing the window stops the downloads
--- that still run.
---
--- What is behind the pictures is written once: WezTerm drops a whole picture as soon as a cell inside it is written,
--- so moving the selection only changes the row of names, and the frame never changes.

local M = {}

local canvas = require("images.canvas")

---@class Images.Board.Tile
---@field picture string file or address
---@field path string|nil the file to show; nil for an address that is not loaded
---@field net Images.Remote.Net|nil the address, while it is not loaded
---@field broken string|nil why the file cannot be shown
---@field info Images.Info|false|nil what ImageMagick says of a file whose header has no size (an SVG); false: nothing
---@field wait Images.Drawable.Wait|nil it is being converted or shrunk
---@field place Images.Placement|nil where it sits in the window, 0-based; nil without room
---@field canvas Images.Canvas
---@field text integer namespace of what is written in it

---@class Images.Board
---@field win integer
---@field buf integer
---@field tiles Images.Board.Tile[]
---@field at integer the chosen tile
---@field columns integer|nil as asked for
---@field blocks boolean
---@field hidden boolean under a zen window opened from it
---@field queued boolean a redraw of everything is queued
---@field asking boolean ImageMagick is asked for the size of a file
---@field closed boolean
---@field lists Images.Remote.Handle[] what `a` has started

---@type Images.Board|nil
local open = nil

local NAMES = vim.api.nvim_create_namespace("images.board.names")
local GROUP = "images.board"

local function notify()
  return require("lib.nvim.notify").create("[images]")
end

---@return ImagesNvim.Config
local function cfg()
  return require("images.config").get()
end

---@param board Images.Board
---@return boolean
local function alive(board)
  return open == board
    and not board.closed
    and vim.api.nvim_win_is_valid(board.win)
    -- `:edit` in the window: it shows another buffer, the gallery's own is wiped
    and vim.api.nvim_buf_is_valid(board.buf)
end

--- On screen, so that a terminal picture lands in this window and not in another tab or on the zen window.
---@param board Images.Board
---@return boolean
local function visible(board)
  return alive(board) and not board.hidden and vim.api.nvim_win_get_tabpage(board.win) == vim.api.nvim_get_current_tabpage()
end

---@return integer width
---@return integer height
local function window_size()
  local width = math.min(vim.o.columns - 2, require("lib.nvim.window.max_float_width")())
  return math.max(1, width), math.max(1, math.min(vim.o.lines - 4, math.max(6, math.floor(vim.o.lines * 0.8))))
end

--- Places for all tiles in a window of this size.
---@param pictures string[]
---@param columns integer|nil
---@param width integer
---@param height integer
---@return Images.Placement[]
local function places(pictures, columns, width, height)
  return (
    require("images.gallery").layout(pictures, {
      columns = columns,
      gap = cfg().display.gallery_gap,
      top = 0,
      left = 0,
      width = width,
      height = height,
    })
  )
end

--- The cells of a tile above its name.
---@param place Images.Placement
---@return Images.Viewport.Box
local function inner(place)
  return { row_off = place.row, col_off = place.col, cols = place.cols, rows = place.rows - 1 }
end

--- The cells the picture itself takes, in its own shape.
---@param tile Images.Board.Tile
---@return Images.Viewport.Box
local function picture_box(tile)
  return canvas.fit_box(assert(tile.path), inner(assert(tile.place)), tile.info or nil)
end

--- Whether the shape of `tile`'s file has to be asked for before blocks can be sampled for it. A terminal keeps the
--- shape by itself.
---@param tile Images.Board.Tile
---@return boolean
local function shapeless(tile)
  return tile.path ~= nil and tile.info == nil and require("images.pixels").read(tile.path) == nil
end

local show_tile

--- Ask ImageMagick for the shapes that are missing, in the background and one after the other: a gallery of SVGs is
--- neither to hold the editor nor to start a process for each of them at once.
---@param board Images.Board
---@return nil
local function ask_shapes(board)
  if board.asking or not alive(board) then return end
  for _, tile in ipairs(board.tiles) do
    if tile.place and not tile.broken and shapeless(tile) then
      board.asking = true
      return require("images.info").collect_async(assert(tile.path), function(info)
        board.asking = false
        tile.info = info or false
        if visible(board) then show_tile(board, tile) end
        ask_shapes(board)
      end)
    end
  end
end

---@param board Images.Board
---@return nil
local function write_names(board)
  vim.api.nvim_buf_clear_namespace(board.buf, NAMES, 0, -1)
  for i, tile in ipairs(board.tiles) do
    if tile.place then
      local width = tile.place.cols
      local name = canvas.fit(require("images.remote").tail(tile.picture), width)
      local pad = math.floor((width - vim.fn.strdisplaywidth(name)) / 2)
      local text = (" "):rep(pad) .. name
      text = text .. (" "):rep(width - vim.fn.strdisplaywidth(text))
      vim.api.nvim_buf_set_extmark(board.buf, NAMES, tile.place.row + tile.place.rows - 1, 0, {
        virt_text = { { text, i == board.at and "PmenuSel" or "Comment" } },
        virt_text_pos = "overlay",
        virt_text_win_col = tile.place.col,
      })
    end
  end
end

---@param board Images.Board
---@param tile Images.Board.Tile
---@param lines string[]
---@return nil
local function write(board, tile, lines)
  canvas.text(board.buf, tile.text, inner(assert(tile.place)), lines)
end

--- Show what `tile` holds: its picture, or the text in place of one.
---@param board Images.Board
---@param tile Images.Board.Tile
---@return nil
function show_tile(board, tile)
  if not tile.place then
    tile.canvas:clear()
    vim.api.nvim_buf_clear_namespace(board.buf, tile.text, 0, -1)
    return
  end
  if tile.net then return write(board, tile, require("images.remote").describe(tile.net, "<CR>")) end
  if tile.broken then return write(board, tile, { "cannot be shown: " .. tile.broken }) end

  local path = assert(tile.path)
  local function settled(ok, err)
    if not alive(board) then return end
    if ok then
      vim.api.nvim_buf_clear_namespace(board.buf, tile.text, 0, -1)
    else
      tile.broken = err or "no reason given"
      tile.canvas:clear()
      show_tile(board, tile)
    end
  end
  if board.blocks then
    if not tile.canvas.shown then write(board, tile, { "drawing …" }) end
    if shapeless(tile) then return ask_shapes(board) end
    return tile.canvas:paint(path, picture_box(tile), settled)
  end
  local drawable = require("images.drawable")
  if tile.wait then tile.wait.cancel() end
  if not drawable.ready(path) then
    write(board, tile, { "drawing …" })
    tile.wait = drawable.wait(path, {
      still = function()
        return alive(board)
      end,
      go = function(err)
        if err then return settled(false, err) end
        if visible(board) then show_tile(board, tile) end
      end,
    })
    return
  end
  -- The text goes first: whatever Neovim writes into the cells afterwards takes the picture away again.
  vim.api.nvim_buf_clear_namespace(board.buf, tile.text, 0, -1)
  local anchor = require("images.anchor")
  local row, col = anchor.content_origin(board.win)
  local pad_row, pad_col = anchor.padding()
  local box = picture_box(tile)
  settled(require("images.terminal").draw(path, row + box.row_off + pad_row, col + box.col_off + pad_col, box.cols, box.rows))
end

--- Show everything again, once, when Neovim has painted the window.
---@param board Images.Board
---@return nil
local function show_all(board)
  if board.queued then return end
  board.queued = true
  vim.schedule(function()
    board.queued = false
    if not visible(board) then return end
    if not board.blocks then require("images.terminal").clear() end
    for _, tile in ipairs(board.tiles) do
      show_tile(board, tile)
    end
  end)
end

--- The title of the frame, in a window `width` cells wide: block graphics are named there, with what speaks against a
--- picture, or somebody takes the coloured cells for a broken one.
---@param count integer
---@param blocks boolean
---@param width integer
---@return string
local function title(count, blocks, width)
  if not blocks then return (" %d pictures "):format(count) end
  local why = require("images.terminal").capability(cfg().display.assume_supported).reason
  local text = (" %d pictures, as block graphics: %s "):format(count, why or "this terminal cannot draw pictures")
  return canvas.fit(text, width)
end

--- Give every tile its place in the window as it is now.
---@param board Images.Board
---@return nil
local function arrange(board)
  local width, height = vim.api.nvim_win_get_width(board.win), vim.api.nvim_win_get_height(board.win)
  canvas.room(board.buf, height)
  -- cut to the width, so it follows that too
  if board.blocks then
    local text = title(#board.tiles, true, width)
    pcall(vim.api.nvim_win_set_config, board.win, { title = text, title_pos = "center" })
  end
  local pictures = vim.tbl_map(function(tile)
    return tile.picture
  end, board.tiles)
  local found = places(pictures, board.columns, width, height)
  for i, tile in ipairs(board.tiles) do
    tile.place = found[i]
  end
  board.at = math.max(1, math.min(board.at, #found))
  write_names(board)
end

--- Move the choice by `delta` tiles; stops at the ends.
---@param delta integer
---@return nil
local function move(delta)
  local board = open
  if not (board and alive(board)) then return end
  local to = board.at + delta
  local tile = board.tiles[to]
  if not (tile and tile.place) then return end
  board.at = to
  write_names(board)
end

---@param board Images.Board
---@return integer
local function columns_of(board)
  local first = board.tiles[1].place
  local n = 0
  for _, tile in ipairs(board.tiles) do
    if first and tile.place and tile.place.row == first.row then n = n + 1 end
  end
  return math.max(1, n)
end

---@param tile Images.Board.Tile
---@return nil
local function stop(tile)
  local net = tile.net
  if net and net.handle then net.handle.cancel() end
  if net then tile.net = { url = net.url, state = "idle" } end
end

--- The answer to `net`, asked for by `tile`.
---@param board Images.Board
---@param tile Images.Board.Tile
---@param net Images.Remote.Net
---@param path string|nil
---@return nil
local function answered(board, tile, net, path)
  -- Closed, or stopped and asked for again: this answer is nobody's.
  if not alive(board) or tile.net ~= net then return end
  if path then
    tile.net, tile.path = nil, path
  end
  -- Under the zen window it waits: shown when the board is.
  if visible(board) then show_tile(board, tile) end
end

--- `a`: load every picture from the net that has a tile and is not loaded.
---@return nil
function M.load_all()
  local board = open
  -- Switched off: the tiles say so already.
  if not (board and alive(board)) or not cfg().display.remote.enabled then return end
  local nets, of = {}, {} ---@type Images.Remote.Net[], table<Images.Remote.Net, Images.Board.Tile>
  for _, tile in ipairs(board.tiles) do
    if tile.place and tile.net and tile.net.state ~= "loading" then
      nets[#nets + 1] = tile.net
      of[tile.net] = tile
    end
  end
  if #nets == 0 then return end
  board.lists[#board.lists + 1] = require("images.remote").load_all(nets, function(net, path)
    answered(board, of[net], net, path)
  end)
  for _, net in ipairs(nets) do
    if of[net].net == net then show_tile(board, of[net]) end
  end
end

--- `<CR>`: load the chosen picture from the net, or open the chosen picture large.
---@return nil
function M.enter()
  local board = open
  if not (board and alive(board)) then return end
  local tile = board.tiles[board.at]
  if not (tile and tile.place) then return end

  local net = tile.net
  if net then
    if net.state == "loading" then return end
    require("images.remote").load(net, function(path)
      answered(board, tile, net, path)
    end)
    if tile.net == net and net.state == "loading" then show_tile(board, tile) end
    return
  end

  local pictures = vim.tbl_map(function(each)
    return each.picture
  end, board.tiles)
  -- Hidden meanwhile, or its pictures would stand out from behind the window in front.
  board.hidden = true
  pcall(vim.api.nvim_win_set_config, board.win, { hide = true })
  require("images.terminal").clear()
  if not require("images.zen").open(tile.picture, { list = pictures, index = board.at }) then M.uncover() end
end

--- Bring the board back once the zen window opened from it is gone.
---@return nil
function M.uncover()
  local board = open
  if not (board and alive(board) and board.hidden) or require("images.zen").is_open() then return end
  board.hidden = false
  pcall(vim.api.nvim_win_set_config, board.win, { hide = false })
  pcall(vim.api.nvim_set_current_win, board.win)
  show_all(board)
end

---@param board Images.Board
---@return nil
local function bind(board)
  local keymap = require("lib.nvim.bindings.keymap")
  local function map(keys, rhs, desc)
    for _, lhs in ipairs(keys) do
      keymap("n", lhs, rhs, { buffer = board.buf, nowait = true }, "images: gallery: " .. desc)
    end
  end
  local function step(of)
    return function()
      move(of(board) * vim.v.count1)
    end
  end
  local function one()
    return 1
  end
  map({ "l", "<Right>", "<Tab>" }, step(one), "the next picture")
  map({ "h", "<Left>", "<S-Tab>" }, function()
    move(-vim.v.count1)
  end, "the previous picture")
  map({ "j", "<Down>" }, step(columns_of), "the picture below")
  map({ "k", "<Up>" }, function()
    move(-columns_of(board) * vim.v.count1)
  end, "the picture above")
  map({ "<CR>" }, M.enter, "load the picture from the net, or open the picture large")
  map({ "a" }, M.load_all, "load all pictures from the net")
  map({ "x" }, function()
    local tile = board.tiles[board.at]
    if tile and tile.net and tile.net.state == "loading" then
      stop(tile)
      show_tile(board, tile)
    end
  end, "stop loading")
  map({ "q", "<Esc>" }, M.close, "close")
  -- Nothing to scroll to, and scrolling takes the pictures along.
  map({ "<ScrollWheelUp>", "<ScrollWheelDown>", "<ScrollWheelLeft>", "<ScrollWheelRight>" }, "<Nop>", "nothing to scroll")
end

---@param board Images.Board
---@return nil
local function watch(board)
  local autocmd = require("lib.nvim.bindings.autocmd")
  local group = autocmd.group(GROUP, true)
  autocmd.create("VimResized", function()
    if not alive(board) then return end
    local width, height = window_size()
    pcall(vim.api.nvim_win_set_config, board.win, { width = width, height = height })
    require("lib.nvim.window.center")(board.win)
    arrange(board)
    show_all(board)
  end, { group = group, desc = "images.board: the gallery follows the size of the editor" })
  autocmd.create("WinResized", function(ev)
    local changed = (type(ev.data) == "table" and ev.data.windows) or (vim.v.event and vim.v.event.windows) or {}
    if not alive(board) or not vim.tbl_contains(changed, board.win) then return end
    arrange(board)
    show_all(board)
  end, { group = group, desc = "images.board: the gallery follows the size of its window" })
  autocmd.create("TabEnter", function()
    if visible(board) then show_all(board) end
  end, { group = group, desc = "images.board: draw again when its tab page comes back" })
  autocmd.create("WinScrolled", function()
    if alive(board) then canvas.unscroll(board.win) end
  end, { group = group, pattern = tostring(board.win), desc = "images.board: the pictures are not scrolled away" })
  autocmd.create("WinClosed", function(ev)
    local closed = tonumber(ev.match)
    if closed == board.win then return M.close() end
    if not alive(board) then return end
    if board.hidden then
      vim.schedule(M.uncover)
    elseif not board.blocks and closed and require("images.zen").overlaps(closed, board.win) then
      -- The terminal has dropped the cells under it.
      show_all(board)
    end
  end, { group = group, desc = "images.board: clean up, or draw again when a float over it closes" })
  autocmd.create("BufWipeout", function()
    -- Not from within `:edit`, which has not finished with the window yet.
    vim.schedule(function()
      if open == board then M.close() end
    end)
  end, { group = group, buffer = board.buf, desc = "images.board: clean up when the window shows another buffer" })
end

--- Open the gallery window on `pictures`.
---@param pictures string[] files and addresses
---@param columns integer|nil
---@return boolean ok
function M.open(pictures, columns)
  M.close()
  local width, height = window_size()
  local room = #places(pictures, columns, width, height)
  if room == 0 then
    notify().warn("not enough room for a gallery — enlarge the window or use fewer images")
    return false
  end
  local blocks = require("images.ascii").wanted()
  if not blocks then require("images.guard").check() end
  require("images").end_passing()
  local remote = require("images.remote")
  local all = vim.iter(pictures):any(remote.is_remote) and "a load all   " or ""

  local win, buf = require("lib.nvim.window.make_scratch")({
    width = width,
    height = height,
    modifiable = false,
    title = title(#pictures, blocks, width),
    title_pos = "center",
    footer = (" <CR> load or open   %sx stop loading   q close "):format(all),
    footer_pos = "right",
  })
  if not win or not buf then
    notify().error("could not open the gallery window")
    return false
  end

  ---@type Images.Board
  local board = {
    win = win,
    buf = buf,
    tiles = {},
    at = 1,
    columns = columns,
    blocks = blocks,
    hidden = false,
    queued = false,
    asking = false,
    closed = false,
    lists = {},
  }
  for i, picture in ipairs(pictures) do
    local net = remote.is_remote(picture)
    board.tiles[i] = {
      picture = picture,
      path = not net and picture or nil,
      net = net and { url = picture, state = "idle" } or nil,
      canvas = canvas.new(buf, "board." .. i),
      text = vim.api.nvim_create_namespace("images.board.text." .. i),
    }
  end
  open = board
  arrange(board)
  bind(board)
  watch(board)
  -- The texts at once, the pictures when Neovim has painted the window.
  for _, tile in ipairs(board.tiles) do
    if tile.net then show_tile(board, tile) end
  end
  show_all(board)
  if room < #pictures then notify().warn(("%d of %d images not shown"):format(#pictures - room, #pictures)) end
  return true
end

---@return boolean
function M.is_open()
  return open ~= nil and alive(open)
end

--- Close the gallery window and stop what it is loading (a no-op when none is open). A window that shows another
--- buffer by now is the user's and stays.
---@return nil
function M.close()
  local board = open
  if not board then return end
  open = nil
  board.closed = true
  pcall(vim.api.nvim_del_augroup_by_name, GROUP)
  -- First, or stopping one of them would start the next.
  for _, list in ipairs(board.lists) do
    list.cancel()
  end
  for _, tile in ipairs(board.tiles) do
    stop(tile)
    tile.canvas:clear()
  end
  if vim.api.nvim_win_is_valid(board.win) then
    if vim.api.nvim_win_get_buf(board.win) == board.buf then
      pcall(vim.api.nvim_win_close, board.win, true)
    else
      -- the title counts pictures that are gone, the footer names keys that are
      pcall(vim.api.nvim_win_set_config, board.win, { title = "", footer = "" })
    end
  end
  require("images.terminal").clear()
end

return M
