-- TESTS/browse_remote_spec.lua — `:Image pickers`: pictures from the net in the list, and what the preview shows.
--
-- snacks.nvim is not here; its picker is replaced by one that hands out the options, and the preview is called as
-- snacks does. That none of it sends a request: remote_no_request_spec.lua.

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
    available = blocks.available,
    sample = blocks.sample_file,
    show = images.show,
    gallery = images.gallery,
    snacks = package.loaded["snacks.picker"],
    notify = vim.notify,
  }
  local log, said, opts = {}, {}, nil
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  terminal.draw = function(path)
    log[#log + 1] = "draw " .. vim.fs.basename(path)
    return true
  end
  terminal.clear = function()
    log[#log + 1] = "clear"
  end
  package.loaded["snacks.picker"] = {
    pick = function(given)
      opts = given
    end,
  }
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

    browse.open("cwd")
    H.eq(#opts.items, 3, "two files and the address, once")
    local file, net = opts.items[1], opts.items[3]
    H.eq(net.file, nil, "an address is no file: the picker's edit keys would hand it to netrw")
    H.falsy(net.text:find("s3cret", 1, true) or net.text:find("pw", 1, true), "it is listed without its secrets")
    H.eq(opts.format(net, {})[1][1], net.text, "... and shown like that")
    browse.open("cfile")
    H.eq(#opts.items, 3, "the scope of the file: its links too")
    browse.open("path", dir)
    H.eq(#opts.items, 2, "a directory asked for by name: what is in it")
    browse.open("cwd")

    -- ── the preview ────────────────────────────────────────────────────────
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 40, height = 12 })
    local preview = {
      reset = function()
        vim.api.nvim_buf_clear_namespace(buf, -1, 0, -1)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
      end,
      set_lines = function(_, lines)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      end,
      notify = function(_, msg, _, more)
        said[#said + 1] = msg .. ((more or {}).item == false and "" or vim.inspect(net))
      end,
    }
    local function show(item)
      log = {}
      opts.preview({ item = item, win = win, buf = buf, preview = preview })
    end
    local function text()
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), " ")
    end
    show(file)
    H.eq(log[#log], "draw a.png", "a file is drawn")
    show(net)
    H.eq(table.concat(log, " "), "clear", "an address: the picture before goes, nothing is drawn")
    H.contains(text(), "https://h.example/x.png?…", "... the address stands there")
    H.contains(text(), "<CR> loads and shows it", "... and what loads it")
    H.falsy(text():find("s3cret", 1, true), "... without its secrets")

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
      opts.confirm({
        selected = function()
          return items
        end,
        close = function() end,
      }, items[#items])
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
    browse.open("cwd")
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
    wishes[#wishes].done(nil, "no delegate")
    vim.wait(20)
    H.eq(said[1], "no delegate", "a failure says why, and does not print the entry")
    vim.api.nvim_win_close(win, true)
  end)
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  terminal.draw, terminal.clear, terminal.capability = real.draw, real.clear, real.capability
  blocks.available, blocks.sample_file, terminal.available = real.available, real.sample, real.can_draw
  images.show, images.gallery, vim.notify = real.show, real.gallery, real.notify
  package.loaded["snacks.picker"] = real.snacks
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
