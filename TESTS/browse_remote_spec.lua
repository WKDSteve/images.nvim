-- TESTS/browse_remote_spec.lua — `:Image pickers`: pictures from the net in the list, and what the preview shows.
--
-- The list is the stand-in of lib.nvim.pick: it hands out the options, and the preview is called as an engine does.
-- With the real list of lib.nvim: browse_list_spec.lua. That none of it sends a request: remote_no_request_spec.lua.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, browse, blocks = require("images"), require("images.browse"), require("images.blocks")
  local terminal, config = require("images.terminal"), require("images.config")
  local real = {
    draw = terminal.draw,
    clear = terminal.clear,
    capability = terminal.capability,
    can_draw = terminal.available,
    is_showing = terminal.is_showing,
    available = blocks.available,
    sample = blocks.sample_file,
    show = images.show,
    gallery = images.gallery,
    notify = vim.notify,
  }
  local log, said, opts = {}, {}, nil
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  terminal.is_showing = function()
    return log[#log] ~= nil and log[#log] ~= "clear"
  end
  terminal.draw = function(path)
    log[#log + 1] = "draw " .. vim.fs.basename(path)
    return true
  end
  terminal.clear = function()
    log[#log + 1] = "clear"
  end
  local pick = require("lib.nvim.pick").testing.fake()
  ---@param ... string
  local function open(...)
    browse.open(...)
    opts = pick.calls[#pick.calls].opts
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false, remote = { enabled = true } } })
  local cwd = vim.fn.getcwd()

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir))) -- /tmp is a link on macOS, a buffer has the real folder
    local X = "https://user:pw@h.example/x.png?token=s3cret"
    H.write(dir .. "/a.png", require("images.testcard").build(640, 360))
    H.write(dir .. "/b.png", require("images.testcard").build(200, 400))
    H.write(dir .. "/doc.md", ("![a](a.png)\n![x](%s)\n![x](%s)\n"):format(X, X))
    vim.cmd.cd(vim.fn.fnameescape(dir))
    vim.api.nvim_set_current_buf(vim.fn.bufadd(dir .. "/doc.md"))
    vim.fn.bufload(0)

    open("cwd")
    H.eq(#opts.items, 3, "two files and the address, once")
    local file, net = opts.items[1], opts.items[3]
    H.eq(opts.location(net), nil, "an address is no file: the engine's edit keys would hand it to netrw")
    H.eq(opts.location(file).file, dir .. "/a.png", "a file is where it is")
    H.eq(opts.format(file), "a.png", "... and listed below the root")
    local shown = opts.format(net)
    H.contains(shown, "h.example", "the address is listed")
    H.falsy(shown:find("s3cret", 1, true) or shown:find("pw", 1, true), "... without its secrets")
    open("cfile")
    H.eq(#opts.items, 3, "the scope of the file: its links too")
    open("path", dir)
    H.eq(#opts.items, 2, "a directory asked for by name: what is in it")
    open("cwd")

    -- ── the preview ────────────────────────────────────────────────────────
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 40, height = 12 })
    vim.bo[buf].modifiable = false -- as in the list of pickers.nvim
    local function show(item)
      log = {}
      local got = opts.preview(item, { winid = win, bufnr = buf })
      if got then
        vim.bo[buf].modifiable = true
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, got.lines)
        vim.bo[buf].modifiable = false
      end
    end
    --- What is deferred has run.
    local function settle()
      vim.wait(20)
    end
    local function text()
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), " ")
    end
    show(file)
    H.eq(#log, 0, "not in the tick that may have opened the window: Neovim would paint it over the picture")
    settle()
    H.eq(log[#log], "draw a.png", "a file is drawn")
    show(file)
    settle()
    vim.api.nvim_win_set_height(win, 8)
    opts.preview(file, { winid = win, bufnr = buf })
    settle()
    H.eq(#vim.tbl_filter(function(what)
      return what == "draw a.png"
    end, log), 2, "again when its window has another size")
    vim.api.nvim_win_set_height(win, 12)
    show(file)
    show(net)
    settle()
    H.eq(table.concat(log, " "), "clear", "an address: the picture before goes, one on its way does not come")
    H.contains(text(), "https://h.example/x.png?…", "... the address stands there")
    H.contains(text(), "<CR> loads and shows it", "... and what loads it")
    H.falsy(text():find("s3cret", 1, true), "... without its secrets")
    show(file)
    H.eq(text(), "", "the address does not stay under the next picture")
    pick:cancel()
    settle()
    H.eq(log[#log], "clear", "the list is gone: the picture goes")
    H.falsy(vim.tbl_contains(log, "draw a.png"), "... and none comes after it")
    H.eq(opts.preview(net, {}).lines[1], shown, "a list without a preview window shows the entry")
    H.eq(opts.preview(file, {}).lines[1], "a.png", "... a file, too")
    open("cwd")

    -- ── choosing ───────────────────────────────────────────────────────────
    local got
    images.show = function(path)
      got = path
    end
    images.gallery = function(paths)
      got = paths
    end
    local function choose(...)
      local items = { ... }
      opts.on_select(items[#items], { current = items[#items], marked = items, items = items })
      open("cwd")
    end
    choose(net)
    H.eq(got, X, "<CR> hands the whole address to :Image show")
    choose(file, net)
    H.eq(table.concat(got, " "), dir .. "/a.png " .. X, "several go to the gallery")

    -- ── a terminal without pictures: block graphics, as :Image show ────────
    terminal.capability = function()
      return { ok = false, reason = "a test" }
    end
    blocks.available = function()
      return true
    end
    local wishes = {}
    blocks.sample_file = function(path, cols, rows, done)
      wishes[#wishes + 1] = { name = vim.fs.basename(path), cols = cols, rows = rows, done = done }
    end
    config.setup({ display = { terminal_probe = false, remote = { enabled = true } } })
    require("images.guard").reset()
    said = {}
    open("cwd")
    H.eq(#said, 0, "no warning about the terminal: there is something to see")
    local ns = vim.api.nvim_create_namespace("images.canvas.browse")
    local function rows()
      return #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
    end
    local function answer(wish)
      wish.done(("\100"):rep(blocks.frame_bytes(wish.cols, wish.rows)))
      vim.wait(20)
    end
    show(opts.items[1])
    H.eq(wishes[1].cols, 40, "a.png over the whole width")
    H.ok(wishes[1].rows < 12, "... in its shape")
    answer(wishes[1])
    H.eq(rows(), wishes[1].rows, "painted into the preview")
    H.eq(#log, 0, "nothing goes to the terminal")

    -- the cursor runs on while a picture is made
    show(opts.items[2])
    H.eq(rows(), 0, "the next entry does not keep the picture before")
    show(opts.items[3])
    answer(wishes[2])
    H.eq(rows(), 0, "a late picture does not come over the address")
    H.contains(text(), "h.example", "... which still stands there")
    show(opts.items[1])
    wishes[#wishes].done(nil, "no\ndelegate")
    vim.wait(20)
    H.eq(text():match("^%s*(.-)%s*$"), "no delegate", "a failure says why, where the picture would be")
    show(opts.items[2])
    local late = wishes[#wishes]
    pick:cancel()
    answer(late)
    H.eq(rows(), 0, "nothing is painted once the list is gone")
    vim.api.nvim_win_close(win, true)
  end)
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  terminal.is_showing = real.is_showing
  terminal.draw, terminal.clear, terminal.capability = real.draw, real.clear, real.capability
  blocks.available, blocks.sample_file, terminal.available = real.available, real.sample, real.can_draw
  images.show, images.gallery, vim.notify = real.show, real.gallery, real.notify
  pick:restore()
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
