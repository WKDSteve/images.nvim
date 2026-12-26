-- TESTS/remote_download_spec.lua — several downloads at once, stopping one, and what of an address is shown.
--
-- The download program is a stand-in (`vim.system`): it writes the file it was given and ends when the spec says so.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local remote, config = require("images.remote"), require("images.config")
  local executable = require("lib.nvim.cross.executable")
  local progress = require("lib.nvim.progress")
  local real_system, real_exists, real_create = vim.system, executable.exists, progress.create

  ---@type { url: string, out: string, finish: fun(code: integer), killed: integer|nil }[]
  local calls = {}
  progress.create = function()
    local function nothing() end
    return { update = nothing, finish = nothing, cancel = nothing, on_cancel = nothing }
  end
  executable.exists = function(name)
    return name == "curl"
  end
  vim.system = function(argv, _, on_exit)
    local call = { url = argv[#argv] }
    for i, arg in ipairs(argv) do
      if arg == "-o" then call.out = argv[i + 1] end
    end
    H.write(call.out, "part of a picture")
    call.finish = function(code)
      on_exit({ code = code, signal = 0, stdout = "200\n", stderr = "curl: cannot get https://u:pw@h.example/a.png?token=s3cret" })
    end
    calls[#calls + 1] = call
    return {
      kill = function(_, signal)
        call.killed = signal
        call.finish(0)
      end,
    }
  end
  config.setup({ display = { remote = { enabled = true, allow_private_hosts = true } } })

  local answers = {} ---@type string[]
  ---@param name string
  local function waiter(name)
    return function(path, err)
      answers[#answers + 1] = name .. (path and " got it" or " " .. tostring(err))
    end
  end
  local function settle(n)
    vim.wait(2000, function()
      return #answers >= n
    end, 5)
    vim.wait(30)
  end
  local function url(name)
    return ("https://pics.example/%d/%s"):format(vim.uv.hrtime(), name)
  end

  local passed, failure = pcall(function()
    -- ── the same picture asked for twice: one request, two answers ─────────
    local a = url("a.png")
    remote.fetch(a, waiter("first"))
    remote.fetch(a, waiter("second"))
    H.eq(#calls, 1, "a picture on its way is not asked for a second time")
    calls[1].finish(0)
    settle(2)
    H.eq(table.concat(answers, ", "), "first got it, second got it", "both get the answer")

    -- ── one of two gives up: the download goes on for the other ────────────
    calls, answers = {}, {}
    local b = url("b.png")
    local first = remote.fetch(b, waiter("first"))
    remote.fetch(b, waiter("second"))
    first.cancel()
    H.eq(calls[1].killed, nil, "somebody still waits: nothing is stopped")
    calls[1].finish(0)
    settle(1)
    H.eq(table.concat(answers, ", "), "second got it", "only who still waits is answered")

    -- ── nobody waits any more: stopped, no answer, no file ─────────────────
    calls, answers = {}, {}
    local c = url("c.png")
    local only = remote.fetch(c, waiter("only"))
    only.cancel()
    vim.wait(50)
    H.eq(calls[1].killed, 9, "the download program is stopped")
    H.eq(#answers, 0, "a stopped download answers nobody")
    H.falsy(vim.uv.fs_stat(calls[1].out), "the unfinished file is gone")
    remote.fetch(c, waiter("again"))
    H.eq(#calls, 2, "asked for again, the picture is asked for anew")
    calls[2].finish(0)
    settle(1)
    H.eq(answers[1], "again got it", "... and arrives")

    -- ── one that raises keeps nobody from the answer ───────────────────────
    calls, answers = {}, {}
    local d = url("d.png")
    remote.fetch(d, function()
      answers[#answers + 1] = "raised"
      error("on purpose")
    end)
    remote.fetch(d, waiter("other"))
    -- its error is reported as ever, by the loop: caught here, the runner counts it as a failure
    local real_schedule, raised = vim.schedule, nil
    vim.schedule = function(fn)
      real_schedule(function()
        local ok, why = pcall(fn)
        if not ok then raised = why end
      end)
    end
    calls[1].finish(0)
    vim.schedule = real_schedule
    settle(2)
    H.contains(raised or "", "on purpose", "the error is not swallowed")
    H.eq(table.concat(answers, ", "), "raised, other got it", "the one behind it is answered too")

    -- ── the same address twice in one list: one request, both places get it ─
    calls, answers = {}, {}
    local twice = url("twice.png")
    local nets = { { url = twice, state = "idle" }, { url = twice, state = "idle" } }
    local paths = {}
    local function fill(net, path)
      paths[net] = path
      answers[#answers + 1] = "place"
    end
    remote.load_all(nets, fill)
    H.eq(#calls, 1, "one address is asked for once")
    calls[1].finish(0)
    settle(2)
    H.ok(paths[nets[1]], "the first place gets the picture")
    H.eq(paths[nets[2]], paths[nets[1]], "... the second the same one")

    calls, answers = {}, {}
    local half = url("half.png")
    nets, paths = { { url = half, state = "idle" }, { url = half, state = "idle" } }, {}
    remote.load_all(nets, fill)
    nets[1].handle.cancel()
    H.eq(calls[1].killed, nil, "one place gives up: the other still waits for the download")
    calls[1].finish(0)
    settle(1)
    H.eq(paths[nets[1]], nil, "nothing for the stopped one")
    H.ok(paths[nets[2]], "... the picture for the other")

    -- ── leaving Neovim stops what is running ───────────────────────────────
    calls, answers = {}, {}
    remote.fetch(url("e.png"), waiter("late"))
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "images.remote" })
    H.eq(calls[1].killed, 9, "leaving stops the download")
    vim.wait(30)
    H.falsy(vim.uv.fs_stat(calls[1].out), "... and leaves no unfinished file")

    -- ── a failure does not show the secrets of the address ─────────────────
    calls, answers = {}, {}
    remote.fetch(url("f.png"), waiter("failed"))
    calls[1].finish(22)
    settle(1)
    H.contains(answers[1], "h.example/a.png", "the message says which picture")
    H.falsy(answers[1]:find("s3cret", 1, true) or answers[1]:find("pw", 1, true), "... without password and token")
  end)
  vim.system, executable.exists, progress.create = real_system, real_exists, real_create

  -- ── label ─────────────────────────────────────────────────────────────────
  local shown = {
    ["https://example.com/a/b.png"] = "https://example.com/a/b.png",
    ["https://example.com:8443/b.png"] = "https://example.com:8443/b.png",
    ["http://[2001:db8::1]:80/b.png"] = "http://[2001:db8::1]:80/b.png",
    ["https://user:pw@example.com/b.png"] = "https://example.com/b.png",
    ["https://user:pw@example.com"] = "https://example.com",
    ["https://example.com/b.png?X-Amz-Signature=abc#frag"] = "https://example.com/b.png?…",
    ["https://example.com/b.png#access_token=abc"] = "https://example.com/b.png?…",
    ["https://example.com/x;jsessionid=abc/b.png"] = "https://example.com/x/b.png?…",
    -- a `/` in the password: where the host begins is anybody's guess
    ["https://user:p/w@example.com/b.png"] = "https://…",
    ["https://user:1/w@example.com/b.png"] = "https://…",
    ["https://example.com/a\27[31mb.png"] = "https://example.com/a?[31mb.png",
  }
  for address, want in pairs(shown) do
    H.eq(remote.label(address), want, "label of " .. address)
  end
  H.eq(
    remote.scrub("two: https://u:p@h.example/a.png?t=1 and ftp://x:y@h.example/b.png end"),
    "two: https://h.example/a.png?… and ftp://h.example/b.png end",
    "scrub: every address in a text"
  )

  -- ── placeholder ───────────────────────────────────────────────────────────
  local lines = table.concat(remote.placeholder("https://u:p@h.example/a.png?t=1", "<CR> loads it"), "\n")
  H.contains(lines, "https://h.example/a.png?…", "the placeholder names the address")
  H.contains(lines, "<CR> loads it", "... and how to load the picture")
  config.setup(nil)
  lines = table.concat(remote.placeholder("https://h.example/a.png", "<CR> loads it"), "\n")
  H.contains(lines, "display.remote.enabled", "with remote pictures off it names the option")
  H.falsy(lines:find("<CR>", 1, true), "... and offers no key that could not load anything")
  if not passed then error(failure, 0) end
end
