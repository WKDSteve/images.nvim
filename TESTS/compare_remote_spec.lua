-- TESTS/compare_remote_spec.lua — `:Image compare` with pictures from the net, and what is on screen when.
--
-- The windows are the real ones (`lib.nvim.ui.kit.compare`, what ui.nvim's `kit.compare` is). `remote.fetch` answers
-- when the spec says so; draws and clears go into one log, because their order is the point: OSC 1337 has no way to
-- take one picture away, a clear after the first of two draws leaves only the second.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local compare, remote, terminal = require("images.compare"), require("images.remote"), require("images.terminal")
  local config, anchor = require("images.config"), require("images.anchor")
  local real = {
    fetch = remote.fetch,
    draw = anchor.draw,
    clear = terminal.clear,
    capability = terminal.capability,
    can_draw = terminal.available,
    kit = package.loaded["ui.kit"],
    notify = vim.notify,
    progress = require("lib.nvim.progress").create,
  }
  local asked, log, scales, said, handle = {}, {}, {}, {}, nil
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
  anchor.draw = function(_, _, path, opts)
    -- without `keep` the real one clears first
    if not (opts and opts.keep) then log = {} end
    local name = vim.fs.basename(path)
    log[#log + 1] = name
    scales[name] = opts and opts.scale
    return true
  end
  terminal.clear = function()
    log = {}
  end
  package.loaded["ui.kit"] = {
    compare = function(opts)
      handle = require("lib.nvim.ui.kit.compare").open(opts)
      return handle
    end,
  }
  local counted = {}
  require("lib.nvim.progress").create = function()
    local function note(_, what)
      counted[#counted + 1] = type(what) == "table" and ("%d/%d"):format(what.current, what.total) or what
    end
    return { update = note, finish = note, cancel = note, on_cancel = function() end }
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false, remote = { enabled = true } } })
  local cwd = vim.fn.getcwd()

  --- What is on screen once everything queued has run.
  local function on_screen()
    vim.wait(30)
    local names = vim.deepcopy(log)
    table.sort(names)
    return table.concat(names, " ")
  end
  ---@param slot string
  local function text(slot)
    vim.wait(30)
    return table.concat(vim.api.nvim_buf_get_lines(handle.slots()[slot].bufnr, 0, -1, false), " ")
  end
  --- The entry the cursor of the list is on, moved there.
  local function go(line)
    for _ = 1, 20 do
      if vim.api.nvim_win_get_cursor(handle.slots().results.winid)[1] == line then return end
      handle.move(1)
    end
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(dir)
    local card = require("images.testcard").build
    H.write(dir .. "/a.png", card(640, 360))
    H.write(dir .. "/b.png", card(200, 400))
    H.write(dir .. "/copy.png", card(64, 36))
    local X, Y = "https://user:pw@h.example/x.png?token=s3cret", "https://h.example/y.png"
    H.write(dir .. "/doc.md", ("![x](%s)\n![y](%s)\n"):format(X, Y))
    vim.cmd.cd(vim.fn.fnameescape(dir))
    vim.api.nvim_set_current_buf(vim.fn.bufadd(dir .. "/doc.md"))
    vim.fn.bufload(0)
    -- the list: a.png, b.png, copy.png, X, Y

    -- ── two files: both stay on screen ─────────────────────────────────────
    compare.open("cwd")
    H.eq(on_screen(), "a.png", "the preview")
    handle.mark()
    go(2)
    H.eq(on_screen(), "a.png b.png", "the marked picture stays while the preview changes")
    handle.confirm()
    H.eq(on_screen(), "a.png b.png", "both sides of the comparison are on screen")
    vim.api.nvim_exec_autocmds("VimResized", {})
    log = {}
    H.eq(on_screen(), "a.png b.png", "... and are drawn again in another size")
    handle.close()
    H.eq(on_screen(), "", "closed: nothing is left")

    -- ── looking for two: addresses are text ────────────────────────────────
    compare.open("cwd")
    go(4)
    local list = table.concat(vim.api.nvim_buf_get_lines(handle.slots().results.bufnr, 0, -1, false), "\n")
    H.contains(list, "https://h.example/x.png?…", "the list has the address")
    H.falsy(list:find("s3cret", 1, true) or list:find("pw", 1, true), "... without its secrets")
    H.contains(text("preview"), "comparing it loads it", "its preview says when it is loaded")
    H.eq(on_screen(), "", "... with no picture left over it")
    handle.mark()
    go(5)
    go(1)
    go(5)
    H.contains(text("marked"), "x.png", "marked it is still only its address")
    H.eq(#asked, 0, "so far nobody was asked")

    -- ── the second choice loads both ───────────────────────────────────────
    handle.confirm()
    H.eq(#asked, 2, "now both are asked for")
    H.contains(text("a"), "loading", "the panes say so")
    H.contains(text("b"), "loading", "... both")
    asked[2].answer(dir .. "/a.png")
    H.eq(on_screen(), "a.png", "the first answer is shown at once")
    H.contains(text("a"), "loading", "... the other pane still waits")
    asked[1].answer(dir .. "/copy.png")
    H.eq(on_screen(), "a.png copy.png", "then both are there")
    H.eq(table.concat(counted, " "), "0/2 1/2 2 of 2 pictures loaded", "the progress counted them")
    H.eq(text("a"), "", "... without a text under them")
    H.ok(scales["copy.png"] < 1 and scales["a.png"] == 1, "the smaller picture is drawn smaller, as with files")
    handle.close()

    -- ── one of them fails ──────────────────────────────────────────────────
    asked = {}
    compare.open("cwd")
    go(1)
    handle.mark()
    go(4)
    handle.confirm()
    asked[1].answer(nil, "download failed: 404")
    H.contains(text("b"), "download failed: 404", "the pane has the reason")
    H.eq(on_screen(), "a.png", "the file beside it is shown")

    -- ── loading it again ───────────────────────────────────────────────────
    local function press(slot, keys)
      vim.api.nvim_set_current_win(handle.slots()[slot].winid)
      vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
    end
    H.contains(text("b"), "<CR> tries again", "... and the way out")
    press("b", "<CR>")
    H.eq(#asked, 2, "<CR> asks once more")
    H.eq(asked[2] and asked[2].url, X, "... for the same address")
    H.contains(text("b"), "loading", "the pane says so")
    press("b", "<CR><CR>")
    H.eq(#asked, 2, "<CR> while it loads asks nobody")
    asked[2].answer(nil, "still down")
    H.contains(text("b"), "still down", "the new reason")
    press("a", "<CR>")
    H.eq(#asked, 3, "from the pane of the file as well: only one can be meant")
    asked[1].answer(dir .. "/b.png")
    H.eq(on_screen(), "a.png", "a late answer to the first request is nobody's")
    asked[3].answer(dir .. "/copy.png")
    H.eq(on_screen(), "a.png copy.png", "there it is, without opening the comparison again")
    H.ok(scales["copy.png"] < 1, "... in its true relative size")
    press("b", "<CR>")
    H.eq(#asked, 3, "a picture that is there is not asked for again")
    handle.close()

    -- both failed: the one in the pane of the cursor
    asked = {}
    compare.open("cwd")
    go(4)
    handle.mark()
    go(5)
    handle.confirm()
    asked[1].answer(nil, "one")
    asked[2].answer(nil, "two")
    press("b", "<CR>")
    H.eq(#asked, 3, "one request")
    H.eq(asked[3].url, Y, "... for the picture of this pane")
    H.contains(text("a"), "not loaded: one", "the other one stays as it was")

    -- the window shows another buffer when the answer comes
    vim.cmd("enew!")
    asked[3].answer(dir .. "/copy.png")
    H.eq(on_screen(), "", "nothing is drawn over a buffer of the user")
    vim.api.nvim_set_current_win(handle.slots().a.winid)
    press("a", "<CR>")
    handle.close()
    H.ok(asked[4].cancelled, "closing stops the second try as well")
    asked[4].answer(dir .. "/copy.png")
    H.eq(on_screen(), "", "... and its answer draws nothing")
    H.eq(#said, 0, "... and says nothing")

    -- ── closed while they load ─────────────────────────────────────────────
    asked = {}
    compare.open("cwd")
    go(4)
    handle.mark()
    go(5)
    handle.confirm()
    counted = {}
    handle.close()
    H.ok(asked[1].cancelled and asked[2].cancelled, "closing stops both downloads")
    H.eq(counted[#counted], "loading stopped", "... and the progress does not end as if it had finished")
    asked[1].answer(dir .. "/copy.png")
    asked[2].answer(nil, "too late")
    H.eq(on_screen(), "", "late answers draw nothing")
    H.eq(#said, 0, "... and say nothing")

    -- ── remote pictures off ────────────────────────────────────────────────
    config.setup({ display = { assume_supported = true, terminal_probe = false } })
    compare.open("cwd")
    go(4)
    H.contains(text("preview"), "display.remote.enabled", "off: the preview names the option")
    handle.close()

    -- ── a terminal without pictures: a sentence, every time, no blocks ─────
    terminal.capability = function()
      return { ok = false, reason = "a test" }
    end
    for i = 1, 2 do
      said = {}
      compare.open("cwd")
      H.contains(said[1] or "", ":Image compare", "says what cannot be done, time " .. i)
      H.contains(said[1] or "", "no block graphics", "... and that nothing stands in for it")
      handle.close()
    end
  end)
  vim.cmd.stopinsert()
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  remote.fetch, anchor.draw = real.fetch, real.draw
  terminal.clear, terminal.capability, terminal.available = real.clear, real.capability, real.can_draw
  package.loaded["ui.kit"], vim.notify = real.kit, real.notify
  require("lib.nvim.progress").create = real.progress
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
