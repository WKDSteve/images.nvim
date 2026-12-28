-- TESTS/svg_background_spec.lua — an SVG that is shown for the first time is converted in the background.
--
-- `vim.system` is a stand-in for ImageMagick, so this runs the same on every system: it writes half a picture when it
-- starts, sleeps until the spec wakes it, and only then completes the file. Whoever waits for it on the main loop
-- (`:wait()`) fails. Windows are real; what goes to the terminal is recorded.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, zen, board = require("images"), require("images.zen"), require("images.board")
  local terminal, anchor, convert = require("images.terminal"), require("images.anchor"), require("images.convert")
  local config, executable = require("images.config"), require("lib.nvim.cross.executable")
  local real = {
    system = vim.system,
    exists = executable.exists,
    available = terminal.available,
    draw = terminal.draw,
    draw_many = terminal.draw_many,
    notify = vim.notify,
    columns = vim.o.columns,
    lines = vim.o.lines,
  }

  ---@type { source: string, out: string, timeout: integer, killed: boolean, over: boolean, wake: fun(code: integer|nil) }[]
  local runs = {}
  local drawn, said = {}, {}
  executable.exists = function(name)
    return name == "magick" or real.exists(name)
  end
  vim.system = function(argv, opts, on_exit)
    if argv[2] == "identify" or vim.tbl_contains(argv, "identify") then
      vim.schedule(function()
        on_exit({ code = 0, signal = 0, stdout = "SVG 320 180", stderr = "" })
      end)
      return { kill = function() end }
    end
    local out = argv[#argv]
    local source
    for _, arg in ipairs(argv) do
      source = source or arg:match("([^/\\:]+%.svg)$")
    end
    local run = { source = source, out = out, timeout = opts.timeout, killed = false, over = false }
    runs[#runs + 1] = run
    H.write(out, "half a pic")
    local function exit(code, signal)
      if run.over then return end
      run.over = true
      on_exit({ code = code, signal = signal, stdout = "", stderr = code == 0 and "" or "no delegate" })
    end
    function run.wake(code)
      if not run.over and (code or 0) == 0 then H.write(out, require("images.testcard").build(320, 180)) end
      exit(code or 0, 0)
    end
    --- A killed process is gone a moment later, and may have written until then.
    local function die()
      if run.over then return end
      H.write(out, "half a pic")
      exit(0, 9)
    end
    return {
      wait = function()
        if not run.killed then error("the editor waits for ImageMagick") end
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
  local function record(file)
    local data, err = terminal.read_file(file)
    if not data then return false, err end
    drawn[#drawn + 1] = vim.fs.basename(file)
    return true
  end
  terminal.draw = record
  terminal.draw_many = function(placements)
    local n, errors = 0, {}
    for _, place in ipairs(placements) do
      local ok, err = record(place.file)
      n, errors[#errors + 1] = n + (ok and 1 or 0), err
    end
    return n, errors
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local function setup(mode)
    config.setup({
      display = { assume_supported = true, terminal_probe = false, hover_mode = mode, remote = { enabled = true } },
      process = { timeout_ms = 1234 },
    })
  end
  setup("overlay")
  local cache = vim.fn.stdpath("cache") .. "/images.nvim/svg"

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
  --- Unfinished pictures in the cache.
  local function halves()
    local n = 0
    for name in vim.fs.dir(cache) do
      if name:find(".tmp-", 1, true) then n = n + 1 end
    end
    return n
  end
  --- Nothing runs and nothing is left behind, once the views have had the time to ask again.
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
    vim.cmd("enew!")
    nothing_left("between the cases")
    runs, drawn, said = {}, {}, {}
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    vim.o.lines, vim.o.columns = 40, 120
    local count = 0
    local CLEAN = '<svg xmlns="http://www.w3.org/2000/svg" width="320" height="180"><!--%d--></svg>'
    local OUTSIDE = '<svg xmlns="http://www.w3.org/2000/svg"><image href="other.svg"/><!--%d--></svg>'
    --- An SVG no cache has seen.
    local function svg(name)
      count = count + 1
      H.write(("%s/%s.svg"):format(dir, name), CLEAN:format(count))
      return ("%s/%s.svg"):format(dir, name)
    end
    local png = dir .. "/a.png"
    H.write(png, require("images.testcard").build(640, 360))

    -- ── every place that shows a picture ───────────────────────────────────
    local ways = {
      { "zen", zen.open },
      { "show", images.show },
      {
        "the gallery over the text",
        function(file)
          images.gallery({ file, png })
        end,
        "a.png",
      },
      {
        "the gallery window",
        function(file)
          board.open({ file, png })
        end,
        "a.png",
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
        "hover",
        function(file)
          setup("float")
          images.show(file)
        end,
      },
    }
    for i, way in ipairs(ways) do
      fresh()
      local label, open, at_once = way[1], way[2], way[3] or ""
      local file = svg("way" .. i)
      open(file)
      H.eq(shown(), at_once, label .. ": nothing but what is ready is drawn")
      H.eq(#runs, 1, label .. ": one conversion")
      H.eq(runs[1].timeout, 1234, label .. ": within the time limit")
      H.eq(convert.converted(file), nil, label .. ": half a picture is no cache entry")
      runs[1].wake()
      H.eq(shown(), ("way%d.svg"):format(i), label .. ": then it is there")
      H.eq(#runs, 1, label .. ": ... after one process")
      H.ok(convert.converted(file), label .. ": the picture is kept")
      H.eq(#said, 0, label .. ": nothing to say")
    end
    fresh()
    setup("overlay")
    zen.open(dir .. "/way1.svg")
    H.eq(shown(), "way1.svg", "the next time it is there at once")
    H.eq(#runs, 0, "... without a process")

    -- ── one file, several views ────────────────────────────────────────────
    fresh()
    local file = svg("shared")
    local left = vim.api.nvim_get_current_win()
    vim.cmd("vnew")
    local right = vim.api.nvim_get_current_win()
    anchor.draw(left, "full", file, { keep = true })
    anchor.draw(right, "full", file, { keep = true })
    settle()
    H.eq(#runs, 1, "two windows, one conversion")
    vim.api.nvim_win_close(right, true)
    vim.wait(convert.LINGER_MS + 100)
    H.falsy(runs[1].killed, "one of them is closed: the other one still waits")
    runs[1].wake()
    H.eq(shown(), "shared.svg", "... and gets the picture, once")
    fresh()
    file = svg("shared")
    left = vim.api.nvim_get_current_win()
    vim.cmd("vnew")
    anchor.draw(left, "full", file, { keep = true })
    anchor.draw(0, "full", file, { keep = true })
    settle()
    vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
    vim.api.nvim_win_set_buf(left, vim.api.nvim_create_buf(true, false))
    nothing_left("both windows show something else")
    H.ok(runs[1].killed, "the process ends with the last one")

    -- the comparison: both panes, drawn again whenever the cursor of the list moves
    fresh()
    local kit, handle = package.loaded["ui.kit"], nil
    package.loaded["ui.kit"] = {
      compare = function(opts)
        handle = require("lib.nvim.ui.kit.compare").open(opts)
        return handle
      end,
    }
    H.write(dir .. "/pair/a.svg", CLEAN:format(1001))
    H.write(dir .. "/pair/b.svg", CLEAN:format(1002))
    require("images.compare").open("path", dir .. "/pair")
    settle()
    handle.mark()
    handle.move(1)
    settle()
    handle.confirm()
    settle()
    H.eq(#runs, 2, "comparing two SVGs: each is converted once")
    runs[1].wake()
    H.eq(shown(), "a.svg", "the first is shown when it is there")
    runs[2].wake()
    H.contains(shown(), "b.svg", "... then the second")
    H.eq(#runs, 2, "... without another process")
    handle.close()

    fresh()
    H.write(dir .. "/pair/a.svg", CLEAN:format(10011))
    require("images.compare").open("path", dir .. "/pair")
    handle.mark()
    handle.move(1)
    handle.confirm()
    settle()
    runs[1].wake(1)
    H.eq((shown():gsub(" b%.svg", "")), "b.svg", "one that cannot be converted leaves the other one alone")
    H.contains(vim.inspect(vim.api.nvim_win_get_config(handle.slots().a.winid).title), "cannot be drawn", "... and says so")
    handle.close()
    vim.cmd.stopinsert()
    package.loaded["ui.kit"] = kit

    -- the preview of a picker
    fresh()
    H.write(dir .. "/pair/a.svg", CLEAN:format(100111))
    local pick = require("lib.nvim.pick").testing.fake()
    require("images.browse").open("path", dir .. "/pair")
    local asked_for = pick.calls[1].opts
    pick:restore()
    local pane = vim.api.nvim_create_buf(false, true)
    local pane_win = vim.api.nvim_open_win(pane, false, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
    local function noted()
      return table.concat(vim.api.nvim_buf_get_lines(pane, 0, -1, false), " ")
    end
    local function move_to(name)
      asked_for.preview(dir .. "/pair/" .. name, { winid = pane_win, bufnr = pane })
    end
    move_to("a.svg")
    settle()
    H.eq(noted(), "", "a preview that is being converted has nothing to say")
    move_to("b.svg")
    settle()
    H.eq(shown(), "b.svg", "the next entry")
    nothing_left("the entry before")
    H.eq(shown() .. noted(), "", "... whose picture does not come any more")
    runs = {}
    move_to("a.svg")
    settle()
    runs[1].wake(1)
    settle()
    H.eq(noted(), "the image cannot be drawn here", "one that cannot be converted is said where it would be")
    vim.api.nvim_win_close(pane_win, true)

    -- not one process for every SVG of a gallery
    fresh()
    images.gallery({ svg("g1"), svg("g2"), svg("g3") })
    settle()
    H.eq(#runs, convert.MAX_RUNNING, "only some at the same time")
    runs[1].wake()
    settle()
    H.eq(#runs, 3, "then the next")
    runs[2].wake()
    runs[3].wake(1)
    H.eq(shown(), "g1.svg g2.svg", "those that can be converted are shown")
    H.eq(#said, 1, "one sentence for the rest")
    H.contains(said[1], "1 of 3", "... which counts them")

    -- ── nobody waits any more ──────────────────────────────────────────────
    local ends = {
      { "closed", zen.close },
      {
        "the page turned",
        function()
          zen.page(1)
        end,
        "a.png",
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
      file = svg("late")
      zen.open(file, { list = { file, png }, index = 1 })
      settle()
      H.eq(#runs, 1, case[1] .. ": it is being converted")
      case[2]()
      nothing_left(case[1])
      H.ok(runs[1].killed, case[1] .. ": the process was ended")
      H.eq(shown(), case[3] or "", case[1] .. ": the answer is nobody's")
      H.eq(#said, 0, case[1] .. ": ... and no error")
    end

    -- the answer is already on its way when the window goes
    fresh()
    zen.open(svg("late"))
    settle()
    runs[1].wake()
    zen.close()
    H.eq(shown(), "", "an answer that meets a closed window draws nothing")

    fresh()
    images.show(svg("first"))
    settle()
    images.show(png)
    nothing_left("another picture is shown")
    H.eq(shown(), "a.png", "only the last one asked for is drawn")

    fresh()
    images.show(svg("first"))
    settle()
    vim.api.nvim_exec_autocmds("InsertEnter", {})
    nothing_left("the user goes on")
    H.eq(shown(), "", "a picture shown in passing does not come later")

    fresh()
    local one, two = svg("one"), svg("two")
    anchor.draw(0, "full", one, { keep = true })
    anchor.draw(0, "full", two, { keep = true })
    settle()
    runs[#runs].wake()
    H.eq(shown(), "two.svg", "a window gets the picture last asked for")
    nothing_left("the one before")
    H.eq(shown(), "", "... and not the one before")

    -- nothing takes the picture away by itself: it is still not drawn into another window
    fresh()
    config.setup({ display = { assume_supported = true, terminal_probe = false, clear_events = {} } })
    vim.cmd("vnew")
    images.show(svg("elsewhere"))
    settle()
    vim.api.nvim_set_current_win(vim.fn.win_getid(vim.fn.winnr("#")))
    runs[1].wake()
    H.eq(shown(), "", "the user is in another window")
    setup("overlay")

    fresh()
    pcall(vim.api.nvim_del_augroup_by_name, "images.clear") -- or leaving the buffer ends it before
    anchor.draw(0, "full", svg("tab"), { keep = true })
    settle()
    vim.cmd("tabnew")
    runs[1].wake()
    H.eq(shown(), "", "nothing is drawn over another tab page")
    vim.cmd("tabclose!")

    -- a view that asks again keeps the conversion
    fresh()
    zen.open(svg("again"))
    settle()
    zen.resize(-1)
    vim.wait(convert.LINGER_MS + 100)
    H.eq(#runs, 1, "another size: the same conversion")
    H.falsy(runs[1].killed, "... which goes on")
    local function has_note()
      return vim.inspect(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })):find("drawing", 1, true) ~= nil
    end
    H.ok(has_note(), "... and the window says that something is coming")
    runs[1].wake()
    H.eq(shown(), "again.svg", "... for the window as it is now")
    H.falsy(has_note(), "... with nothing left of the note")

    -- ── what went wrong is said once ───────────────────────────────────────
    fresh()
    zen.open(svg("bad"))
    settle()
    runs[1].wake(1)
    settle()
    H.eq(#said, 1, "one message")
    H.contains(said[1], "no delegate", "... with the reason")
    nothing_left("a failure")
    fresh()
    images.show(svg("slow"))
    settle()
    runs[1].wake(124)
    settle()
    H.eq(#said, 1, "too slow: one message")
    H.contains(said[1], "process.timeout_ms", "... which names the limit")
    nothing_left("a timeout")

    -- ── what is converted is what was looked at ────────────────────────────
    fresh()
    file = dir .. "/held.svg"
    H.write(file, OUTSIDE:format(0))
    local err
    convert.to_png_async(file, function(_, why)
      err = why
    end)
    settle()
    H.eq(#runs, 0, "one that refers to other files starts no process")
    H.contains(err or "", "outside", "... and says why")

    file = svg("changed")
    local got
    err = nil
    convert.to_png_async(file, function(out, why)
      got, err = out, why
    end)
    H.write(file, OUTSIDE:format(1))
    settle()
    H.eq(#runs, 0, "changed before its turn: looked at then")
    H.contains(err or "", "outside", "... and refused")

    file = svg("changed")
    got, err = nil, nil
    convert.to_png_async(file, function(out, why)
      got, err = out, why
    end)
    settle()
    H.write(file, OUTSIDE:format(22))
    runs[1].wake()
    settle()
    H.eq(got, nil, "changed meanwhile: that picture is not used")
    H.contains(err or "", "outside", "... the file is looked at anew")
    H.eq(#runs, 1, "... and not converted")

    runs = {}
    file = svg("changed")
    got, err = nil, nil
    convert.to_png_async(file, function(out, why)
      got, err = out, why
    end)
    settle()
    H.write(file, CLEAN:format(333333))
    runs[1].wake()
    settle()
    H.eq(#runs, 2, "a new version that may be converted is")
    H.eq(got, nil, "... and waited for")
    runs[2].wake()
    settle()
    H.eq(got, convert.converted(file), "then it is there")
    H.eq(err, nil)

    runs = {}
    file = svg("restless")
    convert.to_png_async(file, function(_, why)
      err = why
    end)
    for i = 1, convert.TRIES do
      settle()
      H.write(file, CLEAN:format(10 ^ (i + 6)))
      runs[i].wake()
    end
    settle()
    H.eq(#runs, convert.TRIES, "one that never rests is given up")
    H.contains(err or "", "changes", "... with the reason")
    nothing_left("a restless file")

    -- ── Neovim ends ────────────────────────────────────────────────────────
    fresh()
    zen.open(svg("exit"))
    settle()
    H.eq(halves(), 1, "half a picture is in the cache")
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "images.convert" })
    H.ok(runs[1].over, "the process does not outlive the editor")
    H.eq(halves(), 0, "... and leaves nothing")
  end)
  images.clear()
  vim.cmd("silent! tabonly!")
  vim.cmd("silent! only!")
  vim.cmd("enew!")
  vim.wait(convert.LINGER_MS + 50)
  vim.system, executable.exists, vim.notify = real.system, real.exists, real.notify
  terminal.available, terminal.draw, terminal.draw_many = real.available, real.draw, real.draw_many
  vim.o.columns, vim.o.lines = real.columns, real.lines
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
