-- TESTS/remote_no_request_spec.lua — listing pictures and turning pages sends no request.
--
-- Remote pictures are on, and everything down to the download program is real: counted is every start of curl or
-- wget and every look-up of a host's address, the two things a request begins with. The count itself is checked at
-- the end of each part, by the one call that is meant to ask.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, terminal = require("images"), require("images.terminal")
  local executable = require("lib.nvim.cross.executable")
  local real = {
    system = vim.system,
    exists = executable.exists,
    lookup = vim.uv.getaddrinfo,
    draw = terminal.draw,
    draw_many = terminal.draw_many,
    select = vim.ui.select,
    notify = vim.notify,
  }
  require("images.config").setup({
    display = { assume_supported = true, terminal_probe = false, remote = { enabled = true, allow_private_hosts = true } },
  })

  local requests, lookups, said = {}, 0, {}
  executable.exists = function(name)
    return name == "curl"
  end
  vim.system = function(argv, _, on_exit)
    requests[#requests + 1] = table.concat(argv, " ")
    vim.schedule(function()
      on_exit({ code = 22, signal = 0, stdout = "404\n", stderr = "" })
    end)
    return { kill = function() end }
  end
  vim.uv.getaddrinfo = function(...)
    lookups = lookups + 1
    return real.lookup(...)
  end
  terminal.draw = function()
    return true
  end
  terminal.draw_many = function(placements)
    return #placements, {}
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end

  ---@param what string
  local function none(what)
    vim.wait(30)
    H.eq(#requests, 0, what .. ": no request, got " .. table.concat(requests, " | "))
    H.eq(lookups, 0, what .. ": no host looked up")
  end
  --- The counter counts: `what` is an explicit call, and asks once.
  ---@param what string
  local function one(what)
    vim.wait(1000, function()
      return #requests > 0
    end, 5)
    vim.wait(30)
    H.eq(#requests, 1, what .. ": one request")
    H.contains(requests[1] or "", "@h.example/", what .. ": for that picture")
    requests, lookups, said = {}, 0, {}
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(dir)
    for _, name in ipairs({ "a.png", "b.png" }) do
      H.write(dir .. "/" .. name, require("images.testcard").build(64, 36))
    end
    --- A fresh address each time: one in the cache would need no request.
    local function url(name)
      return ("https://user:pw@h.example/%d/%s.png?token=s3cret"):format(vim.uv.hrtime(), name)
    end
    local function document(...)
      H.write(dir .. "/doc.md", "")
      local buf = vim.fn.bufadd(dir .. "/doc.md")
      vim.fn.bufload(buf)
      vim.api.nvim_set_current_buf(buf)
      -- The text below is never written. Neovim 0.13 watches the file and would reload the empty one over it.
      vim.bo[buf].autoread = false
      local lines = {}
      for i, target in ipairs({ ... }) do
        lines[i] = ("![%d](%s)"):format(i, target)
      end
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      vim.bo[buf].modified = false
      vim.api.nvim_win_set_cursor(0, { 1, 6 })
    end

    -- ── :Image list ────────────────────────────────────────────────────────
    local offered
    vim.ui.select = function(items, opts, on_choice)
      offered = { choose = on_choice, items = items, lines = vim.tbl_map(opts.format_item, items) }
    end
    -- ui.nvim's own window, where it is there, is not what this is about
    local kit = package.loaded["ui.kit"]
    package.loaded["ui.kit"] = {}
    document("a.png", url("x"), "b.png", url("y"))
    images.list()
    none(":Image list")
    H.eq(#offered.items, 4, "the list has files and addresses")
    H.contains(offered.lines[2], "https://h.example/", "an address is listed as such")
    H.falsy(table.concat(offered.lines):find("s3cret") or table.concat(offered.lines):find("pw"), "... without its secrets")
    offered.choose(offered.items[2])
    one("choosing it")
    document(url("only"))
    offered = nil
    images.list()
    none(":Image list with one picture, from the net")
    H.ok(offered, "... which is offered, not shown unasked")
    package.loaded["ui.kit"] = kit

    -- ── :Image next / prev, information, counting ──────────────────────────
    document("a.png", url("x"), "b.png", url("y"))
    for _ = 1, 5 do
      images.step(1)
    end
    images.step(-1)
    none(":Image next/prev")

    -- ── zen: turning pages ─────────────────────────────────────────────────
    vim.api.nvim_win_set_cursor(0, { 1, 6 })
    require("images.zen").open()
    for _ = 1, 9 do
      press("n")
    end
    press("3p")
    press("p")
    press("?")
    press("q")
    none("zen, back and forth")
    while require("images.zen").origin().url == nil do
      press("n")
    end
    none("zen on the placeholder")
    press("<CR>")
    one("zen, the load key")
    require("images.zen").close()

    -- ── the gallery: opening, moving, another size ─────────────────────────
    images.gallery()
    H.ok(require("images.board").is_open(), "the gallery window")
    press("lljjhhkk<Tab><Tab><S-Tab>")
    vim.api.nvim_exec_autocmds("VimResized", {})
    none("the gallery, through all tiles")
    press("kkhhh<CR>") -- the first one is a file: large, then through all of them
    press("nnnnpp")
    press("q")
    none("the gallery's pictures in zen")
    press("l<CR>")
    one("the gallery, the load key")
    press("q")

    -- ── :Image pickers, without and with snacks ────────────────────────────
    vim.cmd.cd(vim.fn.fnameescape(dir))
    local snacks = package.loaded["snacks.picker"]
    package.loaded["ui.kit"] = {}
    offered = nil
    images.browse("cwd")
    none(":Image pickers, the plain list")
    H.eq(#offered.items, 4, "two files and two addresses are offered")
    offered.choose(offered.items[3])
    one(":Image pickers, choosing the address")

    local spec
    package.loaded["snacks.picker"] = {
      pick = function(opts)
        spec = opts
      end,
    }
    images.browse("cwd")
    local buf = vim.api.nvim_create_buf(false, true)
    local win = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
    local preview = {
      reset = function() end,
      notify = function() end,
      set_lines = function(_, lines)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      end,
    }
    for _ = 1, 3 do
      for _, item in ipairs(spec.items) do
        spec.preview({ item = item, win = win, buf = buf, preview = preview })
      end
    end
    local function choose(...)
      local items = { ... }
      spec.confirm({
        selected = function()
          return items
        end,
        close = function() end,
      }, items[1])
    end
    choose(unpack(spec.items))
    H.ok(require("images.board").is_open(), "several marked: the gallery")
    none(":Image pickers, the previews and a gallery of all")
    require("images.board").close()
    choose(spec.items[4])
    one(":Image pickers, <CR> on an address")
    vim.api.nvim_win_close(win, true)
    package.loaded["snacks.picker"] = snacks

    -- ── :Image compare ─────────────────────────────────────────────────────
    local handle
    package.loaded["ui.kit"] = {
      compare = function(opts)
        handle = require("lib.nvim.ui.kit.compare").open(opts)
        return handle
      end,
    }
    images.compare("cwd")
    for _ = 1, 9 do
      handle.move(1)
    end
    handle.move(1) -- 11 steps on from the first of 4: the first address is marked
    handle.mark()
    for _ = 1, 9 do
      handle.move(1)
    end
    none(":Image compare, looking for two pictures")
    while handle.slots().results do
      -- a file as the second one: only the marked address is left to ask for
      local cursor = vim.api.nvim_win_get_cursor(handle.slots().results.winid)[1]
      if cursor <= 2 then
        handle.confirm()
      else
        handle.move(1)
      end
    end
    one(":Image compare, the second choice")
    handle.close()
    vim.cmd.stopinsert()
    package.loaded["ui.kit"] = kit
    vim.cmd.cd("-")
  end)
  require("images.zen").close()
  images.clear()
  vim.system, vim.uv.getaddrinfo, executable.exists = real.system, real.lookup, real.exists
  terminal.draw, terminal.draw_many = real.draw, real.draw_many
  vim.ui.select, vim.notify = real.select, real.notify
  require("images.config").setup(nil)
  if not passed then error(failure, 0) end
end
