-- TESTS/remote_list_spec.lua — several pictures from the net asked for together: how many at once, progress, stopping.
--
-- `images.remote.fetch` is a stand-in that answers when the spec says so, `lib.nvim.progress` one that keeps a log.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local remote, progress = require("images.remote"), require("lib.nvim.progress")
  local real = { fetch = remote.fetch, create = progress.create }

  local asked, log, abort = {}, {}, nil
  remote.fetch = function(url, on_done)
    local call = { url = url, answer = on_done }
    asked[#asked + 1] = call
    if url:find("cached", 1, true) then
      on_done("/cache/" .. url:match("[^/]*$"))
      return { cancel = function() end }
    end
    return {
      cancel = function()
        call.cancelled = true
      end,
    }
  end
  progress.create = function()
    local ended = false
    local function note(text)
      if not ended then log[#log + 1] = text end
    end
    return {
      update = function(_, fields)
        note(("%d/%d"):format(fields.current, fields.total))
      end,
      finish = function(_, text)
        note(text)
        ended = true
      end,
      cancel = function(_, text)
        note("cancel: " .. text)
        ended = true
      end,
      on_cancel = function(_, fn)
        abort = fn
      end,
    }
  end

  local answers, nets, handle
  ---@param names string[]
  local function load(names)
    asked, log, abort, answers, nets = {}, {}, nil, {}, {}
    for i, name in ipairs(names) do
      nets[i] = { url = "https://h.example/" .. name, state = "idle" }
    end
    handle = remote.load_all(nets, function(net, path)
      answers[#answers + 1] = net.url:match("[^/]*$") .. (path and "" or " none")
    end)
  end
  local function states()
    return table.concat(
      vim.tbl_map(function(net)
        return net.state
      end, nets),
      " "
    )
  end

  local passed, failure = pcall(function()
    -- ── a few at a time, in order, every one answered ──────────────────────
    load({ "a", "b", "c", "d", "e", "f" })
    H.eq(#asked, 4, "four run at once")
    H.eq(states(), "loading loading loading loading loading loading", "those that wait count as loading too")
    asked[2].answer("/x/b")
    H.eq(#asked, 5, "one is done: the next one starts")
    asked[1].answer(nil, "404")
    H.eq(#asked, 6, "... also after a failure")
    H.eq(nets[1].state .. " " .. nets[1].err, "failed 404", "which keeps its reason")
    for i = 3, 6 do
      asked[i].answer("/x")
    end
    H.eq(table.concat(answers, ", "), "b, a none, c, d, e, f", "each is answered once")
    H.eq(table.concat(log, ", "), "0/6, 1/6, 2/6, 3/6, 4/6, 5/6, 5 of 6 pictures loaded", "the progress counts them")

    -- ── what is there already ──────────────────────────────────────────────
    load({ "cached1", "cached2", "cached3", "cached4", "cached5", "cached6" })
    table.sort(answers)
    H.eq(table.concat(answers, " "), "cached1 cached2 cached3 cached4 cached5 cached6", "from the cache: all at once")

    -- ── one alone, none ────────────────────────────────────────────────────
    load({ "a" })
    asked[1].answer("/x")
    H.eq(#log, 0, "one alone has no progress of its own")
    load({})
    H.eq(#asked + #log, 0, "an empty list does nothing")
    handle.cancel()

    -- ── one is stopped: the others go on ───────────────────────────────────
    load({ "a", "b", "c", "d", "e", "f" })
    nets[6].handle.cancel() -- waits
    nets[1].handle.cancel() -- runs
    H.ok(asked[1].cancelled, "its download is stopped")
    H.eq(asked[5].url, "https://h.example/e", "the next one takes its place")
    asked[1].answer("/x")
    for i = 2, 5 do
      asked[i].answer("/x")
    end
    H.eq(#asked, 5, "one that waited is never asked for")
    H.eq(table.concat(answers, " "), "b c d e", "nobody hears of the stopped ones, late answer or not")
    H.eq(log[#log], "4 of 6 pictures loaded", "the progress ends all the same")

    -- ── the window closes ──────────────────────────────────────────────────
    load({ "a", "b", "c", "d", "e", "f" })
    handle.cancel()
    H.eq(#asked, 4, "stopping all starts none of those that waited")
    for i = 1, 4 do
      H.ok(asked[i].cancelled, "download " .. i .. " is stopped")
      asked[i].answer("/x")
    end
    H.eq(#answers, 0, "no answer")
    H.eq(log[#log], "cancel: loading stopped", "the progress goes")
    handle.cancel()

    -- ── stopped from the progress display: the windows are told ────────────
    load({ "a", "b", "c", "d", "e" })
    asked[1].answer("/x")
    asked[2].answer("/x")
    abort()
    H.eq(table.concat(answers, ", "), "a, b, c none, d none, e none", "each of the rest is reported")
    H.eq(states():match("idle idle idle$"), "idle idle idle", "... as not loaded")
    H.ok(asked[3].cancelled and asked[4].cancelled and asked[5].cancelled, "... and stopped")

    -- ── one that raises ────────────────────────────────────────────────────
    asked = {}
    local five = {}
    for i = 1, 5 do
      five[i] = { url = "https://h.example/" .. i, state = "idle" }
    end
    remote.load_all(five, function()
      error("on purpose", 0)
    end)
    H.falsy(pcall(asked[1].answer, "/x"), "an error is not swallowed")
    H.eq(#asked, 5, "... and the rest goes on")

    -- from the cache the answer comes while the list is still being started
    local schedule, later, heard = vim.schedule, {}, 0
    vim.schedule = function(fn)
      later[#later + 1] = fn
    end
    local cached = {}
    for i = 1, 6 do
      cached[i] = { url = "https://h.example/cached" .. i, state = "idle" }
    end
    local ok = pcall(remote.load_all, cached, function()
      heard = heard + 1
      if heard == 1 then error("on purpose", 0) end
    end)
    vim.schedule = schedule
    H.ok(ok, "the list is handed back")
    H.eq(heard, 6, "... and every picture is answered")
    H.eq(#later, 1, "... the error is raised on its own")
    H.falsy(pcall(later[1]), "... and not swallowed")

    -- ── a download that cannot be started ──────────────────────────────────
    local stand_in = remote.fetch
    remote.fetch = function(url, on_done)
      if url:find("broken", 1, true) then error("cannot start " .. url, 0) end
      return stand_in(url, on_done)
    end
    later = {}
    vim.schedule = function(fn)
      later[#later + 1] = fn
    end
    local started = pcall(load, { "broken1?key=secret", "broken2", "broken3", "broken4", "e", "f" })
    vim.schedule = schedule
    remote.fetch = stand_in
    H.ok(started, "the list is handed back")
    H.eq(#asked, 2, "their slots are free for the rest")
    H.eq(states(), "failed failed failed failed loading loading", "each of them counts as failed")
    H.contains(nets[1].err, "cannot start", "... with the reason")
    H.falsy(nets[1].err:find("secret", 1, true), "... without what the address hides")
    H.eq(nets[1].handle, nil, "... and nothing left to stop")
    H.eq(table.concat(answers, ", "), "broken1?key=secret none, broken2 none, broken3 none, broken4 none", "answered")
    H.eq(#later, 4, "each error is raised on its own")
    H.falsy(pcall(later[1]), "... and not swallowed")
    asked[1].answer("/x")
    asked[2].answer("/x")
    H.eq(log[#log], "2 of 6 pictures loaded", "the progress ends")

    -- ── stopped from the progress display, and the receiver raises ─────────
    asked, abort, later = {}, nil, {}
    local six, told = {}, 0
    for i = 1, 6 do
      six[i] = { url = "https://h.example/" .. i, state = "idle" }
    end
    remote.load_all(six, function()
      told = told + 1
      error("on purpose", 0)
    end)
    vim.schedule = function(fn)
      later[#later + 1] = fn
    end
    local stopped = pcall(abort)
    vim.schedule = schedule
    H.ok(stopped, "stopping goes through")
    H.eq(told, 6, "each is reported")
    for i = 1, 4 do
      H.ok(asked[i].cancelled, "download " .. i .. " is stopped")
    end
    H.eq(#asked, 4, "... and none of those that waited is started")
    H.eq(#later, 6, "each error is raised on its own")
    H.falsy(pcall(later[1]), "... and not swallowed")
  end)
  remote.fetch, progress.create = real.fetch, real.create
  if not passed then error(failure, 0) end
end
