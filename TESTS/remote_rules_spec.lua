-- TESTS/remote_rules_spec.lua — every view that loads a picture from the net keeps the rules of `:Image show`.
--
-- For each way (zen, the gallery's <CR> and `a`, compare, choosing in the picker): the switch, the refusal of a
-- private host, also behind a redirect, the limits given to curl, and the question about an SVG that refers to other
-- files. `images.remote` is real down to the download program, which is a stand-in, as is the resolver.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, zen, board = require("images"), require("images.zen"), require("images.board")
  local terminal, config = require("images.terminal"), require("images.config")
  local proc, info, drawable = require("images.proc"), require("images.info"), require("images.drawable")
  local executable, dialog = require("lib.nvim.cross.executable"), require("lib.nvim.ui.dialog")
  local progress = require("lib.nvim.progress")
  local real = {
    system = vim.system,
    lookup = vim.uv.getaddrinfo,
    exists = executable.exists,
    yesno = dialog.yesno,
    uis = vim.api.nvim_list_uis,
    draw = terminal.draw,
    can_draw = terminal.available,
    has_magick = proc.has_magick,
    collect = info.collect_async,
    ready = drawable.ready,
    notify = vim.notify,
    kit = package.loaded["ui.kit"],
    pick = package.loaded["lib.nvim.pick"],
    create = progress.create,
    lines = vim.o.lines,
    columns = vim.o.columns,
  }
  local cwd = vim.fn.getcwd()
  local requests, questions, drawn, said, handle = {}, {}, {}, {}, nil

  executable.exists = function(name)
    return name == "curl"
  end
  local HELD = '<svg xmlns="http://www.w3.org/2000/svg"><image href="beside.png"/></svg>'
  vim.system = function(argv, _, on_exit)
    local url, out = argv[#argv], nil
    for i, arg in ipairs(argv) do
      if arg == "-o" then out = argv[i + 1] end
    end
    requests[#requests + 1] = table.concat(argv, " ")
    local away = url:find("/moved", 1, true)
    H.write(out, url:find("%.svg$") and HELD or require("images.testcard").build(64, 36))
    vim.schedule(function()
      on_exit({ code = 0, signal = 0, stdout = away and "302\nhttp://127.0.0.1/x.png" or "200\n", stderr = "" })
    end)
    return { kill = function() end }
  end
  vim.uv.getaddrinfo = function(_, _, _, done)
    vim.schedule(function()
      done(nil, { { addr = "93.184.216.34", family = "inet" } })
    end)
    return true
  end
  dialog.yesno = function(question, _, answer)
    questions[#questions + 1] = { text = question, answer = answer }
  end
  vim.api.nvim_list_uis = function()
    return { {} }
  end
  terminal.available = function()
    return true
  end
  terminal.draw = function(path)
    drawn[#drawn + 1] = path
    return true
  end
  proc.has_magick = function()
    return true
  end
  info.collect_async = function(_, done)
    done({ width = 64, height = 36 })
  end
  drawable.ready = function()
    return true
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  progress.create = function()
    local function nothing() end
    return { update = nothing, finish = nothing, cancel = nothing, on_cancel = nothing }
  end
  package.loaded["ui.kit"] = {
    compare = function(opts)
      handle = require("lib.nvim.ui.kit.compare").open(opts)
      return handle
    end,
    select = function(opts)
      opts.on_select(opts.items[2])
    end,
  }
  -- the list of `:Image pickers`: the second entry is chosen, as with `select`
  package.loaded["lib.nvim.pick"] = {
    list = function(opts)
      opts.on_select(opts.items[2], { items = { opts.items[2] } })
    end,
  }

  ---@param remote table
  local function setup(remote)
    config.setup({ display = { assume_supported = true, terminal_probe = false, remote = remote } })
  end
  --- Everything written in any window, and every message: where a way says why there is no picture.
  local function told()
    local out = { table.concat(said, " ") }
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local buf = vim.api.nvim_win_get_buf(win)
      vim.list_extend(out, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
        for _, chunk in ipairs(mark[4].virt_text or {}) do
          out[#out + 1] = chunk[1]
        end
      end
    end
    return (table.concat(out, " "):gsub("%s+", " "))
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
  end
  local function settle()
    vim.wait(60)
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    vim.o.lines, vim.o.columns = 40, 160
    H.write(dir .. "/a.png", require("images.testcard").build(64, 36))
    vim.cmd.cd(vim.fn.fnameescape(dir))
    H.write(dir .. "/doc.md", "")
    local doc = vim.fn.bufadd(dir .. "/doc.md")
    vim.fn.bufload(doc)
    vim.api.nvim_set_current_buf(doc)
    local first = vim.api.nvim_get_current_win()
    ---@param url string
    local function document(url)
      vim.api.nvim_set_current_win(first)
      vim.api.nvim_buf_set_lines(doc, 0, -1, false, { ("![x](%s)"):format(url) })
      vim.bo[doc].modified = false
      vim.api.nvim_win_set_cursor(0, { 1, 5 })
    end

    ---@class Way
    ---@field go fun(url: string)
    ---@field again fun()|nil asks once more for a picture that failed; nil: `go` has no window to do it in
    ---@field quiet boolean|nil a list does not ask about an SVG, `again` does
    ---@type table<string, Way>
    local ways = {
      zen = {
        go = function()
          zen.open()
        end,
        again = function()
          press("<CR>")
        end,
      },
      ["zen, <CR> after paging"] = {
        go = function()
          zen.open(dir .. "/a.png")
          press("n")
          press("<CR>")
        end,
        again = function()
          press("<CR>")
        end,
      },
      ["gallery <CR>"] = {
        go = function(url)
          images.gallery({ url, dir .. "/a.png" })
          press("<CR>")
        end,
        again = function()
          press("<CR>")
        end,
      },
      ["gallery a"] = {
        go = function(url)
          images.gallery({ url, dir .. "/a.png" })
          press("a")
        end,
        again = function()
          press("<CR>")
        end,
        quiet = true,
      },
      compare = {
        go = function()
          images.compare("cwd")
          handle.mark()
          handle.move(1)
          handle.confirm()
        end,
        again = function()
          vim.api.nvim_set_current_win(handle.slots().b.winid)
          press("<CR>")
        end,
        quiet = true,
      },
      picker = {
        go = function()
          images.browse("cwd")
        end,
      },
    }
    local function close()
      if handle then handle.close() end
      handle = nil
      vim.cmd.stopinsert()
      images.clear()
      settle()
      requests, questions, drawn, said = {}, {}, {}, {}
    end
    local n = 0
    ---@param way Way
    ---@param host string
    ---@param name string
    local function go(way, host, name)
      n = n + 1 -- a fresh address each time: nothing of it is in the cache
      local url = ("https://%s/%d-%d/%s"):format(host, vim.uv.hrtime(), n, name)
      document(url)
      way.go(url)
      settle()
    end
    --- The files of the cache among what was drawn.
    local function loaded()
      return #vim.tbl_filter(function(path)
        return path:find("images.nvim/remote", 1, true) ~= nil
      end, vim.tbl_map(vim.fs.normalize, drawn))
    end

    for label, way in vim.spairs(ways) do
      -- ── the switch ───────────────────────────────────────────────────────
      setup({ enabled = false })
      go(way, "h.example", "x.png")
      H.eq(#requests, 0, label .. ": switched off, nobody is asked")
      H.contains(told(), "display.remote.enabled", label .. ": ... and the option is named")
      close()

      -- ── the limits ───────────────────────────────────────────────────────
      setup({ enabled = true, timeout_ms = 7000, max_bytes = 123456 })
      go(way, "h.example", "x.png")
      H.eq(#requests, 1, label .. ": one request")
      H.contains(requests[1], "--max-time 7", label .. ": ... with the time limit")
      H.contains(requests[1], "123456", label .. ": ... and the size limit")
      H.eq(loaded() > 0, true, label .. ": the picture is drawn")
      H.eq(#questions, 0, label .. ": without a question")
      close()

      -- ── private hosts ────────────────────────────────────────────────────
      go(way, "127.0.0.1", "x.png")
      H.eq(#requests, 0, label .. ": a private host is not asked")
      H.contains(told(), "local/private address", label .. ": ... and it says why")
      close()
      go(way, "h.example", "moved/x.png")
      H.eq(#requests, 1, label .. ": a redirect to one is not followed")
      H.contains(told(), "local/private address", label .. ": ... for the same reason")
      H.eq(loaded(), 0, label .. ": ... and nothing is drawn")
      close()

      -- ── an SVG that refers to something outside itself ───────────────────
      go(way, "h.example", "x.svg")
      if way.quiet then
        H.eq(#questions, 0, label .. ": a list asks no question")
        H.contains(told(), "outside itself", label .. ": ... the reason stands there")
        way.again()
        settle()
      end
      H.eq(#questions, 1, label .. ": the SVG is asked about")
      H.contains(questions[1].text, "outside itself", label .. ": ... with the reason")
      H.eq(loaded(), 0, label .. ": before the yes it is not drawn")
      questions[1].answer(false)
      settle()
      H.eq(loaded(), 0, label .. ": nor after a no")
      if way.again then
        H.contains(told(), "tries again", label .. ": the window has the way back")
        way.again()
        settle()
        H.eq(#questions, 2, label .. ": asked for again, asked about again")
        questions[2].answer(true)
        settle()
        H.eq(loaded() > 0, true, label .. ": after a yes it is drawn")
      end
      close()

      -- a yes that comes when the window is gone
      go(way, "h.example", "x.svg")
      if way.quiet then
        way.again()
        settle()
      end
      local late = questions[1]
      close()
      late.answer(true)
      settle()
      H.eq(#drawn, 0, label .. ": a yes after closing draws nothing")
      H.falsy(zen.is_open() or board.is_open(), label .. ": ... and opens nothing")
      close()
    end

    -- ── the user gave the address themselves: that is the yes ──────────────
    document("a.png")
    zen.open(("https://h.example/%d/x.svg"):format(vim.uv.hrtime()), { typed = true })
    settle()
    H.eq(#questions, 0, ":Image zen <address>: no question, as :Image show <address>")
    H.eq(loaded() > 0, true, "... the SVG is drawn")
    close()
  end)
  if handle then pcall(handle.close) end
  vim.cmd.stopinsert()
  images.clear()
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  vim.system, vim.uv.getaddrinfo, executable.exists = real.system, real.lookup, real.exists
  dialog.yesno, vim.api.nvim_list_uis, vim.notify = real.yesno, real.uis, real.notify
  terminal.draw, terminal.available = real.draw, real.can_draw
  proc.has_magick, info.collect_async, drawable.ready = real.has_magick, real.collect, real.ready
  package.loaded["ui.kit"], package.loaded["lib.nvim.pick"] = real.kit, real.pick
  progress.create = real.create
  vim.o.lines, vim.o.columns = real.lines, real.columns
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
