-- TESTS/canvas_spec.lua — `images.canvas`: block graphics in a box of a foreign window.
--
-- ImageMagick is a stand-in that answers when the spec says so: what is checked is which answer is painted, how many
-- processes run at a time, and that the old picture stays until the new one is there.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local canvas, blocks = require("images.canvas"), require("images.blocks")
  local executable = require("lib.nvim.cross.executable")
  local real_system, real_exists = vim.system, executable.exists
  require("images.config").setup(nil)

  ---@type { argv: string, done: fun(code: integer|nil) }[]
  local calls = {}
  executable.exists = function(name)
    return name == "magick" or real_exists(name)
  end
  vim.system = function(argv, _, on_exit)
    calls[#calls + 1] = {
      argv = table.concat(argv, " "),
      done = function(code)
        on_exit({ code = code or 0, signal = 0, stdout = ("\100"):rep(blocks.frame_bytes(60, 40)), stderr = "no delegate" })
      end,
    }
    return { kill = function() end }
  end

  ---@param c Images.Canvas
  ---@return { row: integer, col: integer, width: integer }[]
  local function painted(c)
    local out = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(c.buf, c.ns, 0, -1, { details = true })) do
      local text = mark[4].virt_text[1][1]
      out[#out + 1] = { row = mark[2], col = mark[4].virt_text_win_col, width = vim.fn.strdisplaywidth(text) }
    end
    return out
  end
  ---@param n integer
  local function started(n)
    vim.wait(1000, function()
      return #calls >= n
    end, 5)
    vim.wait(20)
    return #calls
  end
  local function box(cols, rows, row_off, col_off)
    return { cols = cols, rows = rows, row_off = row_off or 0, col_off = col_off or 0 }
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    local function file(name)
      H.write(dir .. "/" .. name, "GIF89a " .. name)
      return dir .. "/" .. name
    end
    local answers = {}
    local function note(name)
      return function(ok, err)
        answers[#answers + 1] = name .. (ok and " ok" or " " .. tostring(err))
      end
    end
    local buf = H.scratch()

    -- ── painted where it was asked for, in every geometry ─────────────────
    for _, cells in ipairs({ "sextant", "half" }) do
      require("images.config").setup({ display = { ascii_fallback = { cells = cells } } })
      calls = {}
      local c = canvas.new(buf, "place")
      c:paint(file("place-" .. cells .. ".png"), box(10, 3, 4, 7), note("place"))
      calls[1].done()
      vim.wait(1000, function()
        return #painted(c) > 0
      end, 5)
      local marks = painted(c)
      H.eq(#marks, 3, cells .. ": one run per row of a flat picture")
      H.eq(marks[1].row, 4, cells .. ": first row of the box")
      H.eq(marks[1].col, 7, cells .. ": first column of the box")
      H.eq(marks[1].width, 10, cells .. ": as wide as the box")
      H.eq(vim.api.nvim_buf_get_lines(buf, 4, 5, false)[1], "", cells .. ": the buffer holds no picture")

      -- ── `:colorscheme` keeps the colours ────────────────────────────────
      local group = vim.api.nvim_buf_get_extmarks(buf, c.ns, 0, -1, { details = true })[1][4].virt_text[1][2]
      local before = vim.api.nvim_get_hl(0, { name = group }).fg
      H.ok(before ~= nil, cells .. ": the blocks have a colour")
      vim.cmd("colorscheme default")
      H.eq(vim.api.nvim_get_hl(0, { name = group }).fg, before, cells .. ": ... also after :colorscheme")
      c:clear()
      H.eq(#painted(c), 0, cells .. ": clear takes the picture away")
    end
    require("images.config").setup(nil)

    -- ── a window dragged to another size: old picture stays, last size wins ─
    calls, answers = {}, {}
    local c = canvas.new(buf, "resize")
    local pic = file("resize.png")
    c:paint(pic, box(10, 3), note("10"))
    calls[1].done()
    vim.wait(1000, function()
      return #painted(c) > 0
    end, 5)
    for width = 11, 30 do
      c:paint(pic, box(width, 3), note(tostring(width)))
    end
    H.eq(#calls, 2, "twenty steps start one process, not twenty")
    H.eq(painted(c)[1].width, 10, "the old picture stays while the new one is made")
    calls[2].done()
    H.eq(started(3), 3, "then the size reached by now follows")
    H.eq(painted(c)[1].width, 10, "a size in between is not shown")
    calls[3].done()
    vim.wait(1000, function()
      return painted(c)[1].width == 30
    end, 5)
    H.eq(painted(c)[1].width, 30, "the last size is what stays")
    H.eq(table.concat(answers, ", "), "10 ok, 30 ok", "only what was painted is reported")
    c:paint(pic, box(30, 3), note("same"))
    c:paint(pic, box(10, 3), note("known"))
    H.eq(#calls, 3, "what is shown, or was sampled before, needs no process")
    H.eq(painted(c)[1].width, 10, "a known sample is painted at once")

    -- ── cleared, or the buffer gone, while the sample is made ─────────────
    calls, answers = {}, {}
    c:paint(file("late.png"), box(12, 3), note("late"))
    c:clear()
    calls[1].done()
    vim.wait(50)
    H.eq(#painted(c), 0, "an answer after clear() paints nothing")
    local gone = vim.api.nvim_create_buf(false, true)
    local lost = canvas.new(gone, "lost")
    lost:paint(file("lost.png"), box(12, 3), note("lost"))
    vim.api.nvim_buf_delete(gone, { force = true })
    calls[2].done()
    vim.wait(50)
    H.eq(#answers, 0, "... and nobody is told")

    -- ── a gallery: two at a time ──────────────────────────────────────────
    calls, answers = {}, {}
    for i = 1, 6 do
      canvas.new(buf, "tile" .. i):paint(file("tile" .. i .. ".png"), box(5, 2), note("tile" .. i))
    end
    H.eq(#calls, 2, "two samples at a time")
    calls[1].done(1)
    H.eq(started(3), 3, "the next one follows, also after a failure")
    H.contains(answers[1], "no delegate", "a failure names the reason")
    for i = 2, 6 do
      started(i)
      calls[i].done()
    end
    vim.wait(1000, function()
      return #answers == 6
    end, 5)
    H.eq(#answers, 6, "every picture is answered")
  end)
  vim.system, executable.exists = real_system, real_exists
  if not passed then error(failure, 0) end

  -- ── texts ─────────────────────────────────────────────────────────────────
  H.eq(canvas.fit("a long name.png", 8), "a long …", "fit cuts")
  H.eq(canvas.fit("short", 8), "short", "fit leaves what fits")
  H.eq(canvas.fit("日本語", 4), "日…", "fit counts cells, not characters")
  H.eq(table.concat(canvas.wrap({ "one two three" }, 8), "|"), "one two|three", "wrap breaks between words")
  H.eq(table.concat(canvas.wrap({ "https://h.example" }, 8), "|"), "https://|h.exampl|e", "wrap breaks an address anywhere")
  H.eq(table.concat(canvas.wrap({ "日本語 x" }, 3), "|"), "日|本|語|x", "... between whole characters")
  H.eq(table.concat(canvas.wrap({ "日本" }, 1), "|"), "日|本", "... also when each is wider than the window")

  -- An address comes out of a document and can be of any length: 8000 characters took 45 seconds.
  local address = "https://h.example/" .. ("a"):rep(8000)
  local before = vim.uv.hrtime()
  local rows = canvas.wrap({ address }, 40)
  local cut = canvas.fit(address, 40)
  H.ok((vim.uv.hrtime() - before) / 1e9 < 5, "a long address does not hold the editor")
  H.eq(table.concat(rows), address, "... and nothing of it is lost")
  H.eq(cut, address:sub(1, 39) .. "…", "... or it is cut")
end
