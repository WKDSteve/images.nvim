-- TESTS/shrink_background_spec.lua — a picture over `display.max_file_mb` is shrunk in the background.
--
-- The same way as an SVG (svg_background_spec.lua), and the same stand-in for ImageMagick: it writes half a picture when
-- it starts, sleeps until the spec wakes it, and only then completes the file. A call that holds the editor is counted, and answers with a failure.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, zen, anchor = require("images"), require("images.zen"), require("images.anchor")
  local terminal, convert, proc = require("images.terminal"), require("images.convert"), require("images.proc")
  local config, cache = require("images.config"), require("images.cache")
  local real = {
    system = vim.system,
    has_magick = proc.has_magick,
    available = terminal.available,
    capability = terminal.capability,
    draw = terminal.draw,
    draw_many = terminal.draw_many,
    showing = terminal.is_showing,
    clear = terminal.clear,
    max_running = convert.MAX_RUNNING,
    notify = vim.notify,
    columns = vim.o.columns,
    lines = vim.o.lines,
  }

  ---@type { shrinks: boolean, argv: string, timeout: integer, killed: boolean, over: boolean, wake: fun(code: integer|nil) }[]
  local runs = {}
  local drawn, said, together, held = {}, {}, 0, 0
  local on_screen, magick = false, true
  proc.has_magick = function()
    return magick
  end
  vim.system = function(argv, opts, on_exit)
    if vim.tbl_contains(argv, "identify") then
      vim.schedule(function()
        on_exit({ code = 0, signal = 0, stdout = "SVG 320 180", stderr = "" })
      end)
      return { kill = function() end }
    end
    if not on_exit then
      held = held + 1
      return {
        wait = function()
          return { code = 1, signal = 0, stdout = "", stderr = "held the editor" }
        end,
      }
    end
    local out = argv[#argv]
    local run = {
      shrinks = vim.tbl_contains(argv, "-resize"),
      argv = table.concat(argv, " "),
      timeout = opts.timeout,
      killed = false,
      over = false,
    }
    runs[#runs + 1] = run
    H.write(out, "half a pic")
    local function exit(code, signal)
      if run.over then return end
      run.over = true
      on_exit({ code = code, signal = signal, stdout = "", stderr = code == 0 and "" or "no memory" })
    end
    function run.wake(code)
      if not run.over and (code or 0) == 0 then H.write(out, require("images.testcard").build(320, 180)) end
      exit(code or 0, 0)
    end
    local function die()
      if run.over then return end
      H.write(out, "half a pic")
      exit(0, 9)
    end
    return {
      wait = function()
        if not run.killed then held = held + 1 end
        die()
      end,
      kill = function()
        run.killed = true
        vim.schedule(die)
      end,
    }
  end
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  terminal.capability = function()
    return { ok = true }
  end
  local function record(file)
    local data, err = terminal.read_file(file)
    if not data then return false, err end
    drawn[#drawn + 1] = vim.fs.basename(file)
    on_screen = true
    return true
  end
  terminal.draw = record
  terminal.draw_many = function(placements)
    together = together + 1
    local n, errors = 0, {}
    for _, place in ipairs(placements) do
      local ok, err = record(place.file)
      n, errors[#errors + 1] = n + (ok and 1 or 0), err
    end
    return n, errors
  end
  terminal.is_showing = function()
    return on_screen
  end
  terminal.clear = function()
    on_screen = false
    return real.clear()
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  ---@param display table|nil
  local function setup(display)
    config.setup({
      display = vim.tbl_extend("force", {
        assume_supported = true,
        terminal_probe = false,
        hover_mode = "overlay",
        max_file_mb = 0.0001, -- 104 bytes
        shrink_px = 500,
        show_on_open = true,
      }, display or {}),
      process = { timeout_ms = 1234 },
    })
    require("images.buffer_view").register(config.get())
  end
  setup()

  local function settle()
    vim.wait(30)
  end
  --- What was drawn since the last call.
  local function shown()
    settle()
    local names = table.concat(drawn, " ")
    drawn = {}
    return names
  end
  local function halves()
    local n = 0
    for _, name in ipairs({ "svg", "shrunk" }) do
      for _, file in ipairs(cache.files(name)) do
        if file.path:find(".tmp-", 1, true) then n = n + 1 end
      end
    end
    return n
  end
  local function nothing_left(label)
    vim.wait(convert.LINGER_MS + 100, function()
      return vim.iter(runs):all(function(run)
        return run.over
      end)
    end, 5)
    for i, run in ipairs(runs) do
      H.ok(run.over, ("%s: no process is left (%d)"):format(label, i))
    end
    settle()
    H.eq(halves(), 0, label .. ": no half picture is left")
  end
  local function fresh()
    images.clear()
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
    nothing_left("between the cases")
    H.eq(held, 0, "the editor was never held")
    runs, drawn, said, together = {}, {}, {}, 0
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    vim.o.lines, vim.o.columns = 40, 120
    local count = 0
    --- A picture over the limit that no cache has seen.
    local function photo(name)
      count = count + 1
      H.write(("%s/%s.png"):format(dir, name), require("images.testcard").build(64, 36) .. (" "):rep(count))
      return ("%s/%s.png"):format(dir, name)
    end
    local function svg(name)
      count = count + 1
      H.write(("%s/%s.svg"):format(dir, name), '<svg xmlns="http://www.w3.org/2000/svg">' .. (" "):rep(count) .. "</svg>")
      return ("%s/%s.svg"):format(dir, name)
    end
    local small = dir .. "/small.png"
    H.write(small, "\137PNG\r\n\26\n\0\0\0\rIHDR\0\0\0\100\0\0\0\50\8\2\0\0\0")

    -- ── every place that shows a picture ───────────────────────────────────
    local ways = {
      { "zen", zen.open },
      { "show", images.show },
      {
        "the gallery over the text",
        function(file)
          images.gallery({ file, small })
        end,
        "small.png",
      },
      {
        "the gallery window",
        function(file)
          require("images.board").open({ file, small })
        end,
        "small.png",
      },
      {
        "a preview",
        function(file)
          require("images.browse").draw_in_window(file, 0)
        end,
      },
      {
        "a picker's preview",
        function(file)
          require("images.integrations.picker").preview(vim.api.nvim_get_current_win(), file)
        end,
      },
      {
        "an opened file",
        function(file)
          vim.cmd.edit(vim.fn.fnameescape(file))
        end,
      },
      {
        "hover",
        function(file)
          setup({ hover_mode = "float" })
          images.show(file)
        end,
      },
    }
    for i, way in ipairs(ways) do
      fresh()
      local label, open, at_once = way[1], way[2], way[3] or ""
      local file = photo("way" .. i)
      open(file)
      H.eq(shown(), at_once, label .. ": nothing but what is ready is drawn")
      H.eq(held, 0, label .. ": the editor goes on")
      H.eq(#runs, 1, label .. ": one process")
      H.ok(runs[1].shrinks, label .. ": ... that shrinks")
      H.contains(runs[1].argv, "500x500>", label .. ": ... to the configured size")
      H.contains(runs[1].argv, " png:", label .. ": ... as what the file is")
      H.eq(runs[1].timeout, 1234, label .. ": within the time limit")
      H.eq(convert.shrunk(file, 500), nil, label .. ": half a picture is no cache entry")
      runs[1].wake()
      H.eq(shown(), ("way%d.png"):format(i), label .. ": then it is there")
      H.eq(#runs, 1, label .. ": ... after one process")
      H.ok(convert.shrunk(file, 500), label .. ": the copy is kept")
      H.eq(#said, 0, label .. ": nothing to say")
    end
    fresh()
    setup()
    anchor.draw(0, "full", dir .. "/way1.png")
    H.eq(table.concat(drawn, " "), "way1.png", "the next time it is there at once")
    H.eq(#runs, 0, "... without a process")

    -- ── nothing to shrink: as ever ─────────────────────────────────────────
    fresh()
    local magick_asked, waited = 0, 0
    proc.has_magick = function()
      magick_asked = magick_asked + 1
      return magick
    end
    anchor.draw(0, "full", small, {
      on_wait = function()
        waited = waited + 1
      end,
    })
    H.eq(table.concat(drawn, " "), "small.png", "under the limit: drawn within the call")
    H.eq(waited, 0, "... without a wait")
    H.eq(magick_asked, 0, "... and without a look for ImageMagick")
    drawn = {}
    images.gallery({ small, small })
    H.eq(table.concat(drawn, " "), "small.png small.png", "a gallery as well")
    H.eq(together, 1, "... in one go")
    setup({ max_file_mb = 0 })
    drawn = {}
    anchor.draw(0, "full", photo("nolimit"))
    H.eq(table.concat(drawn, " "), "nolimit.png", "no limit: drawn within the call")
    H.eq(#runs + magick_asked, 0, "... as it is")

    -- a refusal is said at once too
    local function refused(file)
      local answers = {}
      anchor.draw(0, "full", file, {
        on_done = function(ok, err)
          answers[#answers + 1] = tostring(ok) .. " " .. tostring(err)
        end,
      })
      H.eq(#answers, 1, "refused within the call")
      settle()
      H.eq(#answers, 1, "... once")
      H.eq(#runs, 0, "... without a process")
      return answers[1]
    end
    setup({ shrink_oversized = false })
    H.contains(refused(photo("off")), "`display.shrink_oversized` is off", "not to be shrunk")
    setup()
    magick = false
    H.contains(refused(photo("nomagick")), "needs ImageMagick", "without ImageMagick")
    magick = true
    H.write(dir .. "/other.png", ("push graphic-context\n"):rep(20))
    H.contains(refused(dir .. "/other.png"), "first bytes", "something else under the name of a picture")

    -- ── one file, several views ────────────────────────────────────────────
    fresh()
    local file = photo("shared")
    local left = vim.api.nvim_get_current_win()
    vim.cmd("vnew")
    local right = vim.api.nvim_get_current_win()
    anchor.draw(left, "full", file, { keep = true })
    anchor.draw(right, "full", file, { keep = true })
    settle()
    H.eq(#runs, 1, "two windows, one process")
    vim.api.nvim_win_close(right, true)
    vim.wait(convert.LINGER_MS + 100)
    H.falsy(runs[1].killed, "one of them is closed: the other one still waits")
    runs[1].wake()
    H.eq(shown(), "shared.png", "... and gets the picture, once")
    runs = {}
    file = photo("sizes")
    local sizes = {}
    for _, px in ipairs({ 300, 600, 300 }) do
      convert.shrink_async(file, px, function(out)
        sizes[#sizes + 1] = out
      end)
    end
    settle()
    H.eq(#runs, 2, "another size is another picture")
    runs[2].wake()
    runs[1].wake()
    settle()
    H.eq(#sizes, 3, "each is answered")
    H.eq(sizes[2], sizes[3], "the same size, the same picture")
    H.ok(sizes[1] ~= sizes[2], "... another one, another")

    -- ── one queue with the SVGs ────────────────────────────────────────────
    fresh()
    setup({ max_file_mb = 0.0001 })
    convert.to_png_async(svg("q1"), function() end)
    convert.shrink_async(photo("q2"), 500, function() end)
    convert.shrink_async(photo("q3"), 500, function() end)
    convert.to_png_async(svg("q4"), function() end)
    settle()
    H.eq(#runs, convert.MAX_RUNNING, "converting and shrinking share one limit")
    for i = 1, 4 do
      runs[i].wake()
      settle()
      H.eq(#runs, math.min(4, i + convert.MAX_RUNNING), "... and one queue")
    end

    -- ── an SVG that is too large as a picture: both, one after the other ───
    fresh()
    convert.MAX_RUNNING = 1 -- it must not wait for its own place
    file = svg("both")
    zen.open(file)
    settle()
    H.eq(#runs, 1, "an SVG is converted first")
    H.falsy(runs[1].shrinks)
    runs[1].wake()
    H.eq(shown(), "", "its picture is too large")
    H.eq(#runs, 2, "... and shrunk next")
    H.ok(runs[2].shrinks)
    runs[2].wake()
    H.eq(shown(), "both.svg", "then it is shown")
    H.eq(#runs, 2, "... after two processes")
    -- a use counts as one in the cache by the modification time, which must not make it another picture
    local png = assert(convert.converted(file))
    vim.uv.fs_utime(png, 1700000000, 1700000000)
    anchor.draw(0, "full", file)
    H.eq(table.concat(drawn, " "), "both.svg", "the next time it is there at once")
    H.eq(#runs, 2, "... without a process")
    convert.MAX_RUNNING = real.max_running

    fresh()
    zen.open(svg("both"))
    settle()
    runs[1].wake()
    settle()
    zen.close()
    nothing_left("closed in the second step")
    H.ok(runs[2].killed, "the second process is ended as the first would be")
    H.eq(shown(), "", "... and nothing is drawn")

    fresh()
    file = svg("both")
    zen.open(file)
    settle()
    runs[1].wake()
    settle()
    svg("both")
    runs[2].wake()
    H.eq(shown(), "", "saved during the second step: the old picture is not shown")
    H.eq(#runs, 3, "... the new version is converted")
    H.falsy(runs[3].shrinks)
    runs[3].wake()
    settle()
    runs[4].wake()
    H.eq(shown(), "both.svg", "... and shrunk")
    -- one that is saved all the time
    fresh()
    file = svg("restless")
    local answers = {}
    anchor.draw(0, "full", file, {
      on_done = function(_, err)
        answers[#answers + 1] = err
      end,
    })
    for i = 1, 20 do
      settle()
      if not runs[i] then break end
      if runs[i].shrinks then svg("restless") end
      runs[i].wake()
    end
    settle()
    H.eq(#answers, 1, "one that never rests is given up")
    H.contains(answers[1], "changes", "... with the reason")
    H.ok(#runs < 20, "... after a few processes")

    -- ── nobody waits any more ──────────────────────────────────────────────
    local ends = {
      { "closed", zen.close },
      {
        "the page turned",
        function()
          zen.page(1)
        end,
        "small.png",
      },
      {
        ":enew",
        function()
          vim.cmd("enew!")
        end,
      },
    }
    for _, case in ipairs(ends) do
      fresh()
      file = photo("late")
      zen.open(file, { list = { file, small }, index = 1 })
      settle()
      H.eq(#runs, 1, case[1] .. ": it is being shrunk")
      case[2]()
      nothing_left(case[1])
      H.ok(runs[1].killed, case[1] .. ": the process was ended")
      H.contains(shown(), case[3] or "", case[1] .. ": what is shown now")
      H.eq(convert.shrunk(file, 500), nil, case[1] .. ": nothing is kept")
      H.eq(#said, 0, case[1] .. ": ... and no error")
    end

    fresh()
    images.show(photo("first"))
    settle()
    images.show(small)
    nothing_left("another picture is shown")
    H.eq(shown(), "small.png", "only the last one asked for is drawn")

    -- ── what is shown is what was looked at ────────────────────────────────
    fresh()
    file = photo("changed")
    anchor.draw(0, "full", file)
    settle()
    H.write(file, ("push graphic-context\n"):rep(30))
    runs[1].wake()
    H.eq(shown(), "", "changed meanwhile: that copy is not used")
    H.eq(#runs, 1, "... and what is no picture any more is not given to ImageMagick")
    file = photo("changed")
    anchor.draw(0, "full", file)
    settle()
    photo("changed")
    runs[2].wake()
    H.eq(shown(), "", "another version")
    runs[3].wake()
    H.eq(shown(), "changed.png", "... is shrunk anew")
    file = photo("changed")
    local got
    convert.shrink_async(file, 500, function(out)
      got = out
    end)
    settle()
    photo("changed")
    runs[4].wake()
    settle()
    H.eq(got, nil, "... whoever asks for it")
    runs[5].wake()
    settle()
    H.eq(got, convert.shrunk(file, 500), "... and gets the copy of what is there now")

    -- ── what went wrong is said once ───────────────────────────────────────
    for code, reason in pairs({ [1] = "shrinking failed: no memory", [124] = "shrinking timed out (process.timeout_ms)" }) do
      fresh()
      images.show(photo("bad"))
      settle()
      runs[1].wake(code)
      settle()
      H.eq(#said, 1, "one message")
      H.contains(said[1], reason, "... with the reason")
      H.contains(said[1], "bad.png is 0.0 MB, over `display.max_file_mb`", "... and the setting it is about")
      nothing_left("a failure")
    end

    -- ── an opened file ─────────────────────────────────────────────────────
    local view = require("images.buffer_view")
    fresh()
    vim.cmd.edit(vim.fn.fnameescape(photo("opened")))
    settle()
    runs[1].wake(1)
    settle()
    H.eq(#said, 1, "a file that cannot be shrunk: one message")
    H.contains(said[1], "no memory")
    view.refresh(true)
    settle()
    view.refresh(true) -- the wait is given up for another one
    settle()
    runs[2].wake(1)
    settle()
    H.eq(#said, 1, "... and none for each time it is drawn again")

    fresh()
    vim.cmd.edit(vim.fn.fnameescape(photo("opened")))
    settle()
    local float = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, {
      relative = "editor",
      row = 2,
      col = 2,
      width = 20,
      height = 5,
      style = "minimal",
      noautocmd = true,
    })
    runs[1].wake()
    H.eq(shown(), "", "not over a float that has opened meanwhile")
    vim.api.nvim_win_close(float, true)
    H.eq(shown(), "opened.png", "... but when it is gone")

    -- ── Neovim ends ────────────────────────────────────────────────────────
    fresh()
    zen.open(photo("exit"))
    settle()
    H.eq(halves(), 1, "half a picture is in the cache")
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "images.convert" })
    H.ok(runs[1].over, "the process does not outlive the editor")
    H.eq(halves(), 0, "... and leaves nothing")
  end)
  images.clear()
  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only!")
  vim.cmd("silent! %bwipeout!")
  vim.wait(convert.LINGER_MS + 50)
  vim.system, proc.has_magick, vim.notify = real.system, real.has_magick, real.notify
  convert.MAX_RUNNING = real.max_running
  terminal.available, terminal.capability, terminal.is_showing = real.available, real.capability, real.showing
  terminal.draw, terminal.draw_many, terminal.clear = real.draw, real.draw_many, real.clear
  vim.o.columns, vim.o.lines = real.columns, real.lines
  require("images.guard").reset()
  config.setup(nil)
  require("images.buffer_view").register(config.get())
  if not passed then error(failure, 0) end
end
