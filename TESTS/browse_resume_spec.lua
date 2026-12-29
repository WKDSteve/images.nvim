-- TESTS/browse_resume_spec.lua — `resume` of telescope and snacks brings the list of `:Image pickers` back and shows its
-- pictures again, but does not tell its second end: the picture and what watches it go with the window it is in.
--
-- The list and the terminal are stand-ins.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local browse, config = require("images.browse"), require("images.config")
  local terminal, pick = require("images.terminal"), require("lib.nvim.pick")
  local real = {
    draw = terminal.draw,
    clear = terminal.clear,
    available = terminal.available,
    is_showing = terminal.is_showing,
    list = pick.list,
  }
  local showing, opts = nil, nil ---@type string|nil, table|nil
  terminal.available = function()
    return true
  end
  terminal.is_showing = function()
    return showing ~= nil
  end
  terminal.draw = function(path)
    showing = vim.fs.basename(path)
    return true
  end
  terminal.clear = function()
    showing = nil
  end
  pick.list = function(o)
    opts = o
    return {
      current = function()
        return o.items[1]
      end,
    }
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false } })

  ---@return integer
  local function count()
    return #vim.tbl_filter(function(cmd)
      return (cmd.desc or ""):find("images.browse:", 1, true) == 1
    end, vim.api.nvim_get_autocmds({ event = { "VimResized", "WinClosed" } }))
  end
  local before = count() -- what an earlier spec has left
  ---@return integer
  local function watchers()
    return count() - before
  end
  local wins = {} ---@type integer[]
  --- A window for the picture, as the engine opens one.
  ---@return table surface
  local function surface()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    local win = vim.api.nvim_open_win(buf, false, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
    wins[#wins + 1] = win
    return { winid = win, bufnr = buf }
  end
  ---@param at integer
  ---@param where table
  local function show(at, where)
    assert(opts).preview(opts.items[at], where)
    vim.wait(50) -- it is drawn once the window is there
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    for _, name in ipairs({ "a", "b" }) do
      H.write(("%s/%s.png"):format(dir, name), require("images.testcard").build(64, 36))
    end
    browse.open("path", dir)

    local first = surface()
    show(1, first)
    H.eq(showing, "a.png", "the picture is there")
    H.ok(watchers() > 0, "... and watched")
    vim.api.nvim_win_close(first.winid, true)
    assert(opts).on_close()
    H.eq(showing, nil, "closed: the picture is gone")
    H.eq(watchers(), 0, "... and nothing watches")

    -- ── brought back: no `on_close` any more ───────────────────────────────
    local second = surface()
    show(1, second)
    H.eq(showing, "a.png", "brought back: the picture is there again")
    local watched = watchers()
    show(2, second)
    H.eq(showing, "b.png", "a move: the next one")
    H.eq(watchers(), watched, "... watched once")
    vim.api.nvim_win_close(second.winid, true)
    H.eq(showing, nil, "closed without a word: the picture is gone")
    H.eq(watchers(), 0, "... and nothing watches")

    local third = surface()
    assert(opts).preview(opts.items[1], third)
    vim.api.nvim_win_close(third.winid, true)
    vim.wait(50)
    H.eq(showing, nil, "closed before the picture came: it does not come")

    -- ── the engine opens its windows anew ──────────────────────────────────
    local narrow, wide = surface(), surface()
    show(1, narrow)
    show(1, wide)
    H.eq(watchers(), watched, "another window: only that one is watched")
    vim.api.nvim_win_close(narrow.winid, true)
    H.eq(showing, "a.png", "the window before closes: the picture stays")
    vim.api.nvim_win_close(wide.winid, true)
    H.eq(showing, nil, "its own closes: it goes")
    H.eq(watchers(), 0, "... and nothing watches")
  end)

  for _, win in ipairs(wins) do
    pcall(vim.api.nvim_win_close, win, true)
  end
  pick.list = real.list
  terminal.draw, terminal.clear, terminal.available = real.draw, real.clear, real.available
  terminal.is_showing = real.is_showing
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
