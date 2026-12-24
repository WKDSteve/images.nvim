-- TESTS/zen_blocks_spec.lua — `:Image zen` in a terminal that draws no pictures: block graphics in the same window.
--
-- The window, the painting and the arithmetic are real; ImageMagick is a stand-in that answers when the spec says so.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local zen, blocks, terminal = require("images.zen"), require("images.blocks"), require("images.terminal")
  local executable, config = require("lib.nvim.cross.executable"), require("images.config")
  local real = {
    system = vim.system,
    exists = executable.exists,
    capability = terminal.capability,
    draw = terminal.draw,
    notify = vim.notify,
  }
  local calls, sent, said = {}, 0, {} ---@type { argv: string[], done: fun(code: integer|nil) }[]
  executable.exists = function(name)
    return name == "magick" or real.exists(name)
  end
  vim.system = function(argv, _, on_exit)
    calls[#calls + 1] = {
      argv = argv,
      done = function(code)
        local out = argv[#argv]
        if out:match("%.png$") then H.write(out, require("images.testcard").build(320, 180)) end
        on_exit({ code = code or 0, signal = 0, stdout = ("\100"):rep(blocks.frame_bytes(300, 100)), stderr = "no delegate" })
      end,
    }
    return { kill = function() end }
  end
  terminal.capability = function()
    return { ok = false, reason = "a test" }
  end
  terminal.draw = function()
    sent = sent + 1
    return true
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  config.setup({ display = { terminal_probe = false } })

  local NS = vim.api.nvim_create_namespace("images.canvas.zen")
  ---@return integer|nil row, integer|nil col, integer width, integer rows of the painted cells of the current window
  local function painted()
    local first, col, width, rows = nil, nil, 0, 0
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, NS, 0, -1, { details = true })) do
      first, col = first or mark[2], col or mark[4].virt_text_win_col
      rows = mark[2] - first + 1
      if rows == 1 then width = width + vim.fn.strdisplaywidth(mark[4].virt_text[1][1]) end
    end
    return first, col, width, rows
  end
  local function until_painted(cols)
    vim.wait(1000, function()
      local _, _, width = painted()
      return width > 0 and (not cols or width == cols)
    end, 5)
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    local file = dir .. "/pic.png"
    H.write(file, require("images.testcard").build(640, 360))

    H.ok(zen.open(file), "zen opens")
    H.ok(zen.is_open(), "... its own window, not the small float of :Image show")
    H.eq(vim.bo.modifiable, false, "the lines the blocks sit on cannot be deleted")
    H.eq(#calls, 1, "one process: the sample")
    H.falsy(
      vim.wait(20, function()
        return sent > 0
      end),
      "nothing goes to the terminal"
    )
    calls[1].done()
    until_painted()

    -- The box must be the one a selection is measured against, or the wrong part is cut.
    local win = zen.win() ---@cast win integer
    local w, h = vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win)
    local box = require("images.viewport").image_box(w, h, require("images.anchor").inset(), { x = 0, y = 0, w = 640, h = 360 })
    local row, col, width, rows = painted()
    H.eq(
      ("%s,%s %dx%d"):format(row, col, width, rows),
      ("%d,%d %dx%d"):format(box.row_off, box.col_off, box.cols, box.rows),
      "painted in the picture's box"
    )

    -- ── the same again costs nothing: a float over it closes, its tab comes back
    vim.api.nvim_exec_autocmds("TabEnter", {})
    vim.api.nvim_exec_autocmds("WinResized", { data = { windows = { win } } })
    H.eq(#calls, 1, "events that only make a terminal picture vanish start no process")

    -- ── another size: the old picture stays until the new one is there ─────
    press("<S-Down>")
    H.eq(#calls, 2, "a smaller window asks for a new sample")
    local _, _, still = painted()
    H.eq(still, width, "the old blocks stay meanwhile")
    calls[2].done()
    vim.wait(1000, function()
      local _, _, now = painted()
      return now ~= width
    end, 5)
    local _, _, smaller = painted()
    H.ok(smaller < width and smaller > 0, "then the picture is painted in the new size")

    -- ── zoom shows a cut-out, as with terminal pictures ────────────────────
    press("+")
    H.ok(vim.tbl_contains(calls[3].argv, "-crop"), "+ cuts out the middle")
    calls[3].done()
    vim.wait(1000, function()
      return #calls == 4
    end, 5)
    H.ok(table.concat(calls[4].argv, " "):find("/zoom/", 1, true), "... and samples the cut-out")
    calls[4].done()
    vim.wait(50)

    -- ── scrolled away: put back ────────────────────────────────────────────
    vim.fn.winrestview({ topline = 5 })
    vim.api.nvim_exec_autocmds("WinScrolled", { pattern = tostring(win) })
    H.eq(vim.fn.winsaveview().topline, 1, "the picture cannot be scrolled out of its window")

    -- ── closed before the answer ───────────────────────────────────────────
    zen.close()
    calls = {}
    local other = dir .. "/other.png"
    H.write(other, require("images.testcard").build(100, 300))
    zen.open(other)
    zen.close()
    calls[1].done()
    vim.wait(50)
    H.eq(#said, 0, "an answer for a closed window says nothing")
    H.falsy(zen.is_open(), "... and opens nothing")

    -- ── a picture ImageMagick cannot read: said once ───────────────────────
    calls = {}
    local broken = dir .. "/broken.png"
    H.write(broken, require("images.testcard").build(50, 50))
    zen.open(broken)
    calls[1].done(1)
    vim.wait(1000, function()
      return #said > 0
    end, 5)
    H.eq(#said, 1, "a failure is said once")
    H.contains(said[1], "no delegate", "... with ImageMagick's reason")
    zen.close()

    -- ── a host that needs the real picture (redact) gets no blocks ─────────
    calls, said = {}, {}
    zen.open(file, { fallback = false })
    vim.wait(1000, function()
      return sent > 0
    end, 5)
    H.eq(sent, 1, "fallback = false draws the terminal picture")
    H.eq(#calls, 0, "... and samples nothing")
    zen.close()

    -- ── switched off, or no ImageMagick: as before, a warning and the attempt
    config.setup({ display = { terminal_probe = false, ascii_fallback = { enabled = false } } })
    sent = 0
    zen.open(file)
    vim.wait(1000, function()
      return sent > 0
    end, 5)
    H.eq(sent, 1, "display.ascii_fallback.enabled = false holds for zen too")
    zen.close()
  end)
  zen.close()
  vim.system, vim.notify, executable.exists = real.system, real.notify, real.exists
  terminal.capability, terminal.draw = real.capability, real.draw
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
