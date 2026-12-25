-- TESTS/board_spec.lua — `:Image gallery` as a window: pictures from the net, block graphics.
--
-- `images.remote.fetch` is a stand-in that answers when the spec says so, and what goes to the terminal is recorded.
-- That opening and moving asks nobody down to the download program: remote_no_request_spec.lua.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, board, zen = require("images"), require("images.board"), require("images.zen")
  local remote, terminal, blocks = require("images.remote"), require("images.terminal"), require("images.blocks")
  local config = require("images.config")
  local real = {
    fetch = remote.fetch,
    draw = terminal.draw,
    draw_many = terminal.draw_many,
    can_draw = terminal.available,
    capability = terminal.capability,
    available = blocks.available,
    sample = blocks.sample_file,
    notify = vim.notify,
    progress = require("lib.nvim.progress").create,
    lines = vim.o.lines,
    columns = vim.o.columns,
  }
  local asked, drawn, overlay, said, unreadable = {}, {}, 0, {}, nil
  remote.fetch = function(url, on_done)
    local call = { url = url, answer = on_done }
    asked[#asked + 1] = call
    return {
      cancel = function()
        call.cancelled = true
      end,
    }
  end
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  terminal.draw = function(path, row, col, cols, rows)
    if path == unreadable then return false, "file too large" end
    drawn[#drawn + 1] = { path = path, row = row, col = col, cols = cols, rows = rows }
    return true
  end
  terminal.draw_many = function(placements)
    overlay = overlay + #placements
    return #placements, {}
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local shown_progress = {}
  require("lib.nvim.progress").create = function()
    local function note(_, what)
      shown_progress[#shown_progress + 1] = type(what) == "table" and ("%d/%d"):format(what.current, what.total) or what
    end
    return { update = note, finish = note, cancel = note, on_cancel = function() end }
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false, remote = { enabled = true } } })

  --- Everything written over the cells of the window, line by line.
  local function text()
    local out = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      local chunk = (mark[4].virt_text or {})[1]
      if chunk then out[#out + 1] = chunk[1] end
    end
    return table.concat(out, "\n")
  end
  --- The name that is marked as chosen.
  local function chosen()
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      local chunk = (mark[4].virt_text or {})[1]
      if chunk and chunk[2] == "PmenuSel" then return vim.trim(chunk[1]) end
    end
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
  end
  --- The names of the pictures drawn since the last call.
  local function shown()
    vim.wait(30)
    local names = vim.tbl_map(function(d)
      return vim.fs.basename(d.path)
    end, drawn)
    drawn = {}
    return table.concat(names, " ")
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(dir)
    vim.o.lines, vim.o.columns = 40, 120
    for name, size in pairs({ a = { 640, 360 }, b = { 200, 400 }, c = { 300, 300 }, copy = { 800, 200 } }) do
      H.write(("%s/%s.png"):format(dir, name), require("images.testcard").build(size[1], size[2]))
    end
    local a, b, c, copy = dir .. "/a.png", dir .. "/b.png", dir .. "/c.png", dir .. "/copy.png"
    local X = "https://user:pw@h.example/x.png?token=s3cret"
    local Y = "https://h.example/y.png"

    -- ── files only, in a terminal that draws: no window, as ever ───────────
    H.ok(images.gallery({ a, b }), "a gallery of files")
    H.falsy(board.is_open(), "... goes straight to the terminal")
    H.eq(overlay, 2, "... both of them")

    -- ── with a picture from the net: a window, the address in its place ────
    local doc = vim.api.nvim_get_current_win()
    H.ok(images.gallery({ a, X, b, Y }), "a gallery with pictures from the net")
    H.ok(board.is_open(), "... is a window")
    H.eq(shown(), "a.png b.png", "the files are drawn")
    H.contains(text(), "https://h.example/x.png?…", "the address stands in its tile")
    H.contains(text(), "<CR> loads it", "... with the key")
    H.falsy(text():find("s3cret", 1, true) or text():find("pw", 1, true), "... without its secrets")
    H.eq(chosen(), "a.png", "the first one is chosen")

    -- each inside its own tile: two columns, two rows
    images.gallery({ a, X, b, Y })
    vim.wait(30)
    local first, second = drawn[1], drawn[2]
    H.ok(first.row + first.rows <= second.row, "the tile below starts below")
    H.ok(first.col + first.cols <= 1 + math.floor(vim.o.columns / 2), "the picture stays in its column")
    H.ok(second.rows > 3 and second.cols < second.rows * 2, "an upright picture keeps its shape")
    drawn = {}
    local win = vim.api.nvim_get_current_win()

    -- ── moving ─────────────────────────────────────────────────────────────
    local path = {}
    for _, key in ipairs({ "l", "j", "h", "k", "k", "<Tab>", "<Tab>", "<Tab>", "<Tab>", "<S-Tab>" }) do
      press(key)
      path[#path + 1] = chosen():sub(1, 1)
    end
    H.eq(table.concat(path), "xybaaxbyyb", "h j k l and <Tab> go through the grid and stop at its ends")
    H.eq(#asked, 0, "... without a request")
    H.eq(shown(), "", "... and without drawing anything again")

    -- ── loading two at once; the answers come in the other order ───────────
    press("<S-Tab>")
    press("<CR>")
    H.eq(asked[1].url, X, "<CR> asks for the chosen picture")
    H.contains(text(), "loading", "the tile says so")
    press("<CR>")
    H.eq(#asked, 1, "<CR> again asks no second time")
    press("j")
    press("<CR>")
    H.eq(asked[2].url, Y, "another one meanwhile")
    asked[2].answer(c)
    H.eq(shown(), "c.png", "the answer fills its own tile, nothing else is drawn")
    H.contains(text(), "loading", "the other one still loads")
    asked[1].answer(nil, "download failed: 404")
    H.contains(text(), "404", "a failure stands in its tile")
    H.contains(text(), "tries again", "... with the way out")
    H.eq(#said, 0, "... and nowhere else")

    -- ── stopping ───────────────────────────────────────────────────────────
    press("k")
    press("<CR>")
    press("x")
    H.ok(asked[3].cancelled, "x stops the download")
    H.contains(text(), "<CR> loads it", "the tile is what it was")
    asked[3].answer(copy)
    H.eq(shown(), "", "a late answer changes nothing")
    press("<CR>")
    asked[3].answer(copy)
    H.eq(shown(), "", "... also when it was asked for again")
    asked[4].answer(copy)
    H.eq(shown(), "copy.png", "the new answer counts")

    -- ── another size ───────────────────────────────────────────────────────
    vim.o.columns, vim.o.lines = 90, 30
    vim.api.nvim_exec_autocmds("VimResized", {})
    H.eq(shown(), "a.png copy.png b.png c.png", "all are drawn again")
    H.ok(vim.api.nvim_win_get_width(win) <= 90, "the window fits")
    H.eq(chosen(), "x.png?…", "the choice stays")
    H.eq(#asked, 4, "no request for it")

    -- ── a float over it closes ─────────────────────────────────────────────
    local over = vim.api.nvim_open_win(
      vim.api.nvim_create_buf(false, true),
      false,
      { relative = "editor", row = 5, col = 5, width = 9, height = 3 }
    )
    vim.api.nvim_win_close(over, true)
    H.eq(shown(), "a.png copy.png b.png c.png", "a float took cells away: drawn again")

    -- ── large and back ─────────────────────────────────────────────────────
    press("h")
    press("<CR>")
    H.ok(zen.is_open(), "<CR> on a picture opens it large")
    H.eq(shown(), "a.png", "... only that one is on screen")
    press("n")
    H.contains(text(), "<CR> loads it", "n goes on in the gallery's order: the net picture, as a placeholder")
    H.eq(#asked, 4, "... unasked, though it was loaded in the gallery")
    press("n")
    H.eq(shown(), "b.png", "... then the next")
    press("q")
    vim.wait(30)
    H.falsy(zen.is_open(), "q goes back")
    H.eq(vim.api.nvim_get_current_win(), win, "... to the gallery")
    H.eq(shown(), "a.png copy.png b.png c.png", "... with its pictures")

    -- ── closing stops what runs ────────────────────────────────────────────
    images.gallery({ X, Y })
    press("<CR>")
    press("l")
    press("<CR>")
    shown()
    press("q")
    H.falsy(board.is_open(), "q closes")
    H.eq(vim.api.nvim_get_current_win(), doc, "back in the document")
    H.ok(asked[5].cancelled and asked[6].cancelled, "both downloads are stopped")
    asked[5].answer(copy)
    asked[6].answer(nil, "too late")
    H.eq(shown(), "", "late answers draw nothing")
    H.eq(#said, 0, "... and say nothing")
    -- ── all of them at once ────────────────────────────────────────────────
    asked = {}
    images.gallery({ a, X, b, Y })
    H.contains(vim.api.nvim_win_get_config(0).footer[1][1], "a load all", "the frame names the key")
    shown()
    press("a")
    H.eq(#asked, 2, "a asks for both pictures from the net")
    H.eq(select(2, text():gsub("loading …", "")), 2, "... their tiles say so")
    press("a")
    H.eq(#asked, 2, "a again asks no second time")
    asked[2].answer(c)
    H.eq(shown(), "c.png", "an answer fills its own tile")
    asked[1].answer(nil, "download failed: 404")
    H.contains(text(), "404", "a failure stands in its tile")
    H.eq(table.concat(shown_progress, " "), "0/2 1/2 1 of 2 pictures loaded", "the progress counted them")
    press("a")
    H.eq(#asked, 3, "a once more asks for the one that failed only")
    press("l")
    press("x")
    H.ok(asked[3].cancelled, "x stops it, as one asked for alone")
    press("a")
    press("q")
    H.ok(asked[4].cancelled, "closing stops it")
    asked[4].answer(copy)
    H.eq(shown(), "", "... and a late answer draws nothing")
    images.gallery({ a, X, b, Y, "https://h.example/1", "https://h.example/2", "https://h.example/3", "https://h.example/4" })
    asked = {}
    press("a")
    press("q")
    H.eq(#asked, 4, "closing asks for none of those that still waited")
    H.ok(asked[1].cancelled and asked[4].cancelled, "... and stops the others")
    shown()

    images.gallery({ X, a })
    images.clear()
    H.falsy(board.is_open(), ":Image clear closes it")
    images.gallery({ X, a })
    vim.cmd("quit")
    H.falsy(board.is_open(), "... and so does :quit")
    shown()

    -- ── the window shows another buffer: it is the user's from then on ─────
    local function label(name)
      local of_window = vim.api.nvim_win_get_config(0)[name]
      return type(of_window) == "table" and vim.trim((of_window[1] or { "" })[1]) or of_window or ""
    end
    images.gallery({ X, a })
    H.eq(label("title"), "2 pictures", "the frame counts the pictures")
    H.contains(label("footer"), "q close", "... and names the keys")
    press("<CR>")
    local left = vim.api.nvim_get_current_win()
    local late = asked[#asked]
    shown()
    vim.cmd("enew!")
    vim.wait(30)
    H.falsy(board.is_open(), ":enew ends the gallery")
    H.eq(vim.api.nvim_get_current_win(), left, "... its window stays")
    H.eq(label("title"), "", "... without the title")
    H.eq(label("footer"), "", "... without the footer")
    H.ok(vim.api.nvim_win_get_config(left).relative ~= "", "... still a float")
    late.answer(copy)
    H.eq(shown(), "", "... and a late answer draws nothing into it")
    vim.api.nvim_win_close(left, true)

    -- ── a file that cannot be drawn: its tile says so ──────────────────────
    unreadable = a
    images.gallery({ a, X, b })
    H.eq(shown(), "b.png", "the others are drawn")
    H.contains(text():gsub("%s+", " "), "file too large", "the tile has the reason")
    board.close()
    unreadable = nil

    -- ── no room ────────────────────────────────────────────────────────────
    vim.o.columns, vim.o.lines = 30, 12
    H.falsy(images.gallery({ X, a, b, c, Y, a, b, c, X }), "no room: no window")
    H.contains(said[1] or "", "not enough room", "... but a sentence")
    H.falsy(board.is_open(), "... and none left open")
    vim.o.lines, vim.o.columns = 40, 120

    -- ── remote pictures off ────────────────────────────────────────────────
    config.setup({ display = { assume_supported = true, terminal_probe = false } })
    images.gallery({ X, a })
    H.contains(text():gsub("%s+", " "), "display.remote.enabled", "off: the tile names the option")
    asked = {}
    press("a")
    H.eq(#asked, 0, "... and a asks nobody")
    H.eq(shown(), "a.png", "... the file is shown")
    board.close()

    -- ── block graphics, for files alone too ────────────────────────────────
    terminal.capability = function()
      return { ok = false, reason = "a test" }
    end
    blocks.available = function()
      return true
    end
    local wishes = {}
    blocks.sample_file = function(picture, cols, rows, done)
      wishes[#wishes + 1] = { picture = picture, cols = cols, rows = rows, done = done }
    end
    config.setup({ display = { terminal_probe = false, remote = { enabled = true } } })
    said, overlay = {}, 0
    H.ok(images.gallery({ a, b, X }), "a terminal without pictures")
    H.ok(board.is_open(), "... gets the window")
    vim.wait(30)
    H.eq(#wishes, 2, "the two files are sampled")
    for _, wish in ipairs({ wishes[1], wishes[2] }) do
      wish.done(("\100"):rep(blocks.frame_bytes(wish.cols, wish.rows)))
    end
    vim.wait(30)
    local ns = vim.api.nvim_create_namespace("images.canvas.board.2")
    local marks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
    H.eq(#marks, wishes[2].rows, "the second tile has its rows of blocks")
    H.ok(marks[1][4].virt_text_win_col >= math.floor(vim.api.nvim_win_get_width(0) / 2) - 1, "... in the right column")
    H.falsy(text():find("drawing", 1, true), "nothing is left of the note")
    H.eq(#said, 0, "no warning about the terminal: there is something to see")
    H.eq(#drawn + overlay, 0, "nothing goes to the terminal")
    board.close()

    -- the shape of an SVG only ImageMagick knows: asked in the background, one after the other
    local info, sizes = require("images.info"), {}
    local collect, collect_async = info.collect, info.collect_async
    info.collect = function()
      error("the editor waits for ImageMagick")
    end
    info.collect_async = function(picture, done)
      sizes[#sizes + 1] = { picture = picture, done = done }
    end
    for _, name in ipairs({ "d", "e" }) do
      H.write(("%s/%s.svg"):format(dir, name), '<svg xmlns="http://www.w3.org/2000/svg"/>')
    end
    wishes = {}
    images.gallery({ dir .. "/d.svg", a, dir .. "/e.svg" })
    vim.wait(30)
    H.eq(#wishes, 1, "the picture whose shape is known is sampled at once")
    H.eq(#sizes, 1, "one SVG is asked about")
    sizes[1].done({ width = 100, height = 400 })
    H.eq(#sizes, 2, "... then the next")
    H.eq(vim.fs.basename(wishes[2].picture), "d.svg", "the first is sampled")
    H.ok(wishes[2].cols < wishes[2].rows * 2, "... in its own shape")
    board.close()
    sizes[2].done(nil, "gone")
    vim.wait(30)
    H.eq(#wishes, 2, "an answer after closing starts nothing")
    info.collect, info.collect_async = collect, collect_async
    asked = {}

    -- the document's links
    H.write(dir .. "/doc.md", ("![a](a.png)\n![x](%s)\n"):format(X))
    vim.api.nvim_set_current_buf(vim.fn.bufadd(dir .. "/doc.md"))
    vim.fn.bufload(0)
    H.ok(images.gallery(), "without arguments: the document's pictures")
    H.contains(text(), "https://h.example/x.png?…", "... those from the net too")
    board.close()
    H.ok(images.gallery_range(2, 2), "a range with only a picture from the net")
    H.eq(#asked, 0, "... shown as its address")
    board.close()
  end)
  board.close()
  zen.close()
  remote.fetch, vim.notify = real.fetch, real.notify
  require("lib.nvim.progress").create = real.progress
  terminal.draw, terminal.draw_many, terminal.capability = real.draw, real.draw_many, real.capability
  blocks.available, blocks.sample_file, terminal.available = real.available, real.sample, real.can_draw
  vim.o.lines, vim.o.columns = real.lines, real.columns
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
