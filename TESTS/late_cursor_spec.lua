-- TESTS/late_cursor_spec.lua — an image shown in passing outlives the late reports of what happened before it.
--
-- Neovim reports a cursor movement and a scrolled window on the next pass of its main loop. A headless run has no such
-- loop, so an embedded Neovim with an attached screen gets real keys and clicks; what the terminal would draw is noted.

---@param H table harness from TESTS/harness.lua
return function(H)
  local chan = vim.fn.jobstart({ vim.v.progpath, "--embed", "--clean", "-n", "-i", "NONE" }, { rpc = true })
  assert(chan > 0, "could not start an embedded Neovim: " .. tostring(chan))

  local function lua(code, ...)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
  end

  --- Two passes of the main loop after all input: what was still to be reported has been reported then.
  local function settle()
    for _ = 1, 2 do
      lua("_G.idle = false; vim.api.nvim_input('<F12>')")
      vim.wait(3000, function()
        return lua("return _G.idle")
      end, 5)
      H.ok(lua("return _G.idle"), "the input was read")
    end
  end

  ---@param keys string
  local function press(keys)
    vim.rpcrequest(chan, "nvim_input", keys)
    settle()
  end

  --- "2" = two images drawn and the last one still there, "" = none there.
  ---@return string
  local function shown()
    return lua("return _G.there and tostring(_G.drawn) or ''")
  end

  --- A fresh buffer with an image linked in line 6 and one in line 90, the cursor in line 3, nothing shown.
  local function scene()
    lua([[
      require("images").clear()
      vim.cmd("silent! only | enew!")
      local lines = {}
      for i = 1, 100 do lines[i] = "line " .. i end
      lines[6], lines[90] = "![a](a.png)", "![b](b.png)"
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.api.nvim_buf_set_name(0, _G.dir .. "/doc" .. vim.api.nvim_get_current_buf() .. ".md")
      vim.api.nvim_win_set_cursor(0, { 3, 0 })
      _G.drawn, _G.there = 0, false
    ]])
    settle()
  end

  local done, err = pcall(H.tmpdir, function(dir)
    for _, name in ipairs({ "a.png", "b.png" }) do
      H.write(dir .. "/" .. name, require("images.testcard").build(64, 36))
    end
    vim.rpcrequest(chan, "nvim_eval", "1")
    vim.rpcrequest(chan, "nvim_ui_attach", 80, 30, {})
    lua(
      [[
        vim.o.rtp, _G.dir = ...
        vim.o.mouse, vim.o.mousetime, vim.o.hidden, vim.o.swapfile = "a", 0, true, false
        local images, terminal = require("images"), require("images.terminal")
        images.setup({ display = { assume_supported = true, terminal_probe = false, max_rows = 4 } })
        terminal.available = function() return true end
        terminal.draw = function(_, row) _G.drawn, _G.there, _G.row = _G.drawn + 1, true, row return true end
        terminal.clear = function() _G.there = false end
        local function show() images.show(_G.dir .. "/a.png") end
        local map = vim.keymap.set
        map("n", "<F12>", function() _G.idle = true end)
        map("n", "<F2>", show)
        map("n", "<F3>", function() vim.api.nvim_win_set_cursor(0, { 5, 0 }) show() end)
        map("n", "<F4>", function() images.step(1) end)
        map("n", "<RightMouse>", function() vim.cmd.exec('"normal! \\<LeftMouse>"') show() end)
      ]],
      vim.o.rtp,
      dir
    )

    -- ── what happened before the image ─────────────────────────────────────
    scene()
    press("<F3>")
    H.eq(shown(), "1", "the cursor jumped just before: the image stays")
    press("l")
    H.eq(shown(), "", "... until the cursor really moves")

    scene()
    vim.rpcrequest(chan, "nvim_input_mouse", "right", "press", "", 0, 8, 2)
    vim.rpcrequest(chan, "nvim_input_mouse", "right", "release", "", 0, 8, 2)
    settle()
    H.eq(shown(), "1", "a click that moved the cursor asked for it: the image stays")
    H.eq(lua("return vim.api.nvim_win_get_cursor(0)[1]"), 9, "... and the click did move the cursor")
    press("j")
    H.eq(shown(), "", "... until the cursor really moves")

    -- ── the next image: a jump, and one that scrolls ───────────────────────
    scene()
    press("<F4>")
    H.eq(shown(), "1", "next image: it stays")
    H.eq(lua("return _G.row"), 7, "... below the line it is linked in")
    press("<F4>")
    H.eq(shown(), "2", "the one after it, far below: it stays although the window scrolled")
    H.eq(lua("return _G.row"), lua("return vim.fn.screenrow()") + 1, "... below its line, too")
    press("<C-e>")
    H.eq(shown(), "", "... until the window really scrolls")

    -- ── the same in a window of its own ────────────────────────────────────
    lua([[require("images").setup({ display = { assume_supported = true, terminal_probe = false, hover_mode = "float" } })]])
    scene()
    press("<F4>")
    press("<F4>")
    H.eq(lua("return require('images.hover_float').is_open()"), true, "a float after a jump that scrolled: it stays")
    press("<C-e>")
    H.eq(lua("return require('images.hover_float').is_open()"), false, "... until the window really scrolls")
    lua([[require("images").setup({ display = { assume_supported = true, terminal_probe = false } })]])

    -- ── what happens afterwards ────────────────────────────────────────────
    for name, keys in pairs({
      ["insert mode"] = "i<Esc>",
      ["another buffer"] = ":enew<CR>",
      ["another window"] = ":new<CR>",
      ["the same window scrolled"] = "<C-e>",
    }) do
      scene()
      press("<F2>")
      H.eq(shown(), "1", name .. ": shown")
      press(keys)
      H.eq(shown(), "", name .. ": the image goes")
    end
  end)
  pcall(vim.fn.jobstop, chan)
  if not done then error(err, 0) end
end
