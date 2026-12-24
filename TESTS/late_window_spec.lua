-- TESTS/late_window_spec.lua — the prompts of a paste stay open while another window is entered, and the capture takes
-- its time: image and link go to the document the paste was asked in, and the focus stays. Without a clipboard or a
-- screenshot tool: both captures are stand-ins.

---@param H table harness from TESTS/harness.lua
return function(H)
  local api = vim.api
  local paste = require("images.paste")
  local screenshot = require("images.screenshot")
  local dialog = require("lib.nvim.ui.dialog")
  local kit = {}
  local home = api.nvim_get_current_win()
  local hidden = vim.o.hidden
  vim.o.hidden = true
  local real = {
    kit = package.loaded["ui.kit"],
    input = dialog.input,
    clipboard = paste.clipboard_to_file,
    capture = screenshot.capture,
    available = screenshot.available,
    notify = vim.notify,
  }

  ---@param ask table paste options that make it ask
  local function setup(ask)
    local opts = { confirm_create_dir = false, link_cursor = { startinsert = false } }
    require("images.config").setup({ paste = vim.tbl_extend("force", opts, ask) })
  end

  -- every prompt and the capture wait here until `answer` is called
  local waiting, said
  kit.select = function(o)
    waiting = function(value)
      if value == nil then
        o.on_cancel()
      else
        o.on_select(value)
      end
    end
  end
  package.loaded["ui.kit"] = kit
  dialog.input = function(_, cb)
    waiting = cb
  end
  paste.clipboard_to_file = function(out, cb)
    waiting = function(ok)
      if ok then vim.fn.writefile({ "png" }, out) end
      cb(ok, not ok and "no image" or nil)
    end
  end
  screenshot.capture = paste.clipboard_to_file
  screenshot.available = function()
    return true
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local function answer(value)
    local f = waiting
    waiting = nil
    f(value)
  end

  local bufs, a, b = {}, nil, nil
  local function fresh()
    api.nvim_set_current_win(home)
    vim.cmd("silent! only!")
    said, waiting = {}, nil
    a, b = {}, { win = home }
    for t, tag in pairs({ [a] = "a", [b] = "b" }) do
      t.dir = vim.fn.tempname()
      vim.fn.mkdir(t.dir, "p")
      t.buf = api.nvim_create_buf(true, true)
      bufs[#bufs + 1] = t.buf
      api.nvim_buf_set_name(t.buf, t.dir .. "/doc.md")
      api.nvim_buf_set_lines(t.buf, 0, -1, false, { tag .. "1", tag .. "2", tag .. "3" })
    end
    api.nvim_win_set_buf(home, b.buf)
    vim.cmd("split")
    a.win = api.nvim_get_current_win()
    api.nvim_win_set_buf(a.win, a.buf)
    api.nvim_win_set_cursor(a.win, { 2, 1 })
  end
  local function text(t)
    return table.concat(api.nvim_buf_get_lines(t.buf, 0, -1, false), "|")
  end
  local function marks()
    if not api.nvim_buf_is_valid(a.buf) then return 0 end
    local n = 0
    for _, name in ipairs({ "lib.nvim.buffer.hold", "images.paste.selection" }) do
      n = n + #api.nvim_buf_get_extmarks(a.buf, api.nvim_create_namespace(name), 0, -1, {})
    end
    return n
  end
  local function images(t)
    return #vim.fn.glob(t.dir .. "/assets/*.png", true, true)
  end

  local ways = {
    ["path mode asked"] = { ask = { default_path_mode = false }, answers = { { value = "relative" }, true } },
    ["custom prefix asked"] = {
      ask = { default_path_mode = false },
      answers = { { value = "custom" }, "/cdn", true },
      link = "/cdn",
    },
    ["name asked"] = { ask = { ask_filename = true }, answers = { "shot", true } },
    ["slow clipboard"] = { ask = {}, answers = { true } },
    ["alt text asked"] = { ask = { ask_alt_text = true }, answers = { true, "alt" } },
    ["screenshot, name asked"] = {
      ask = { ask_filename = true },
      answers = { "shot", true },
      run = paste.screenshot,
    },
  }
  for what, way in pairs(ways) do
    setup(way.ask)
    ---@param before? fun()
    ---@param sel? table
    local function detour(before, sel)
      fresh()
      local run = way.run or function()
        paste.run(nil, nil, nil, sel and paste.visual_selection(a.buf))
      end
      if sel then vim.cmd("normal! viw\27") end
      run()
      api.nvim_set_current_win(b.win)
      if before then before() end
      for _, value in ipairs(way.answers) do
        if waiting then answer(value) end
      end
      H.eq(text(b), "b1|b2|b3", what .. ": the other document")
      H.eq(images(b), 0, what .. ": no image beside it")
      H.eq(api.nvim_get_current_win(), b.win, what .. ": the focus stays")
      H.eq(marks(), 0, what .. ": no mark is left")
    end
    local link = "%]%(" .. (way.link or "assets"):gsub("%p", "%%%0") .. "/[^|]*%.png%)"

    detour()
    H.ok(text(a):match("^a1|a!%[[alt]*" .. link .. "2|a3$"), what .. ": the link where it was asked for: " .. text(a))
    H.eq(images(a), 1, what .. ": the image beside the document")

    detour(function()
      api.nvim_buf_set_lines(a.buf, 0, 0, false, { "a0" })
    end)
    H.ok(text(a):match("^a0|a1|a!%[[alt]*" .. link .. "2|a3$"), what .. ": the place moves with the text: " .. text(a))

    detour(function()
      api.nvim_win_close(a.win, true)
    end)
    H.ok(text(a):match("^a1|a!%[[alt]*" .. link .. "2|a3$"), what .. ": window closed, still in the document: " .. text(a))

    detour(function()
      api.nvim_buf_set_lines(a.buf, 1, 2, false, {})
    end)
    H.eq(text(a), "a1|a3", what .. ": line gone, no link")
    H.eq(images(a), 1, what .. ": line gone, the image is kept")
    H.contains(table.concat(said, "|"), "is gone — the image is at", what .. ": line gone, said")

    detour(function()
      api.nvim_buf_delete(a.buf, { force = true })
    end)
    H.contains(table.concat(said, "|"), "the document was closed", what .. ": document closed, said")

    -- each prompt cancelled, the capture failed
    for i = 1, #way.answers do
      if not (what == "alt text asked" and i == 2) then -- cancelled there, the link goes in without one
        fresh();
        (way.run or paste.run)()
        for n = 1, i - 1 do
          answer(way.answers[n])
        end
        local failed = nil
        if way.answers[i] == true then failed = false end
        answer(failed)
        H.eq(text(a), "a1|a2|a3", what .. ": cancelled, no link")
        H.eq(images(a), 0, what .. ": cancelled, no image")
        H.eq(marks(), 0, what .. ": cancelled, no mark is left")
      end
    end

    if not way.run then
      detour(nil, true)
      H.ok(text(a):match("^a1|!%[a2" .. link .. "|a3$"), what .. ": a selection is replaced: " .. text(a))
      detour(function()
        api.nvim_buf_set_text(a.buf, 1, 1, 1, 1, { "x" })
      end, true)
      H.eq(text(a), "a1|ax2|a3", what .. ": a changed selection stays")
    end
  end

  package.loaded["ui.kit"], dialog.input, paste.clipboard_to_file = real.kit, real.input, real.clipboard
  screenshot.capture, screenshot.available, vim.notify = real.capture, real.available, real.notify
  require("images.config").setup(nil)
  api.nvim_set_current_win(home)
  vim.cmd("silent! only!")
  api.nvim_win_set_buf(home, api.nvim_create_buf(true, false))
  for _, buf in ipairs(bufs) do
    pcall(api.nvim_buf_delete, buf, { force = true })
  end
  vim.o.hidden = hidden
end
