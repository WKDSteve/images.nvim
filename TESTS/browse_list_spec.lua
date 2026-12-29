-- TESTS/browse_list_spec.lua — `:Image pickers` in the real list of lib.nvim, which answers without pickers.nvim: the
-- picture of the entry under the cursor in the preview window, marks, and what is left when the list is gone.
--
-- Only the terminal is a stand-in.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, browse, config = require("images"), require("images.browse"), require("images.config")
  local terminal, pick = require("images.terminal"), require("lib.nvim.pick")
  local real = {
    draw = terminal.draw,
    clear = terminal.clear,
    can_draw = terminal.available,
    is_showing = terminal.is_showing,
    show = images.show,
    gallery = images.gallery,
    lines = vim.o.lines,
    columns = vim.o.columns,
  }
  local on_screen, chosen, sent = nil, nil, 0 ---@type table|nil, any, integer
  terminal.available = function()
    return true
  end
  terminal.is_showing = function()
    return on_screen ~= nil
  end
  terminal.draw = function(path, row, col, cols, rows)
    sent = sent + 1
    on_screen = { name = vim.fs.basename(path), row = row, col = col, cols = cols, rows = rows }
    return true
  end
  terminal.clear = function()
    on_screen = nil
  end
  images.show = function(path)
    chosen = path
  end
  images.gallery = function(paths)
    chosen = paths
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false } })
  vim.o.lines, vim.o.columns = 40, 140

  ---@param keys string
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
  end
  --- The words in the prompt, as if typed: the list takes them with a delay.
  ---@param words string
  local function type_words(words)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { words })
    vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
    vim.wait(200)
  end
  --- The name of the picture on the screen, once what is deferred has run.
  ---@return string
  local function shown()
    vim.wait(30)
    return on_screen and on_screen.name or "nothing"
  end
  ---@return integer[] floats
  local function floats()
    return vim.tbl_filter(function(win)
      return vim.api.nvim_win_get_config(win).relative ~= ""
    end, vim.api.nvim_list_wins())
  end
  --- The float the picture lies in.
  ---@return integer|nil
  local function around()
    local d = assert(on_screen)
    for _, win in ipairs(floats()) do
      local pos = vim.api.nvim_win_get_position(win)
      local bottom, right = pos[1] + vim.api.nvim_win_get_height(win) + 2, pos[2] + vim.api.nvim_win_get_width(win) + 2
      if d.row > pos[1] and d.col > pos[2] and d.row + d.rows <= bottom + 1 and d.col + d.cols <= right + 1 then return win end
    end
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    for _, name in ipairs({ "a", "b", "c" }) do
      H.write(("%s/%s.png"):format(dir, name), require("images.testcard").build(64, 36))
    end
    local before = vim.api.nvim_get_current_win()
    local handle
    local list = pick.list
    pick.list = function(opts)
      handle = list(opts)
      return handle
    end
    local ok, err = pcall(function()
      -- ── the preview follows the cursor ───────────────────────────────────
      browse.open("path", dir)
      H.eq(on_screen, nil, "not in the tick that opened the window: Neovim would paint it over the picture")
      H.eq(shown(), "a.png", "the first one is shown")
      H.ok(around(), "... in a window of the list")
      H.ok(around() ~= vim.api.nvim_get_current_win(), "... not in the prompt")
      press("<Down>")
      H.eq(shown(), "b.png", "one down: the second one")
      press("<Up>")
      H.eq(shown(), "a.png", "and back")
      sent = 0
      type_words("png")
      H.eq(shown(), "a.png", "typing that keeps the entry keeps the picture")
      H.eq(sent, 0, "... which is not sent again")
      local function box()
        local win = vim.api.nvim_win_get_config(assert(around()))
        return table.concat({ win.row, win.col, win.width, win.height }, " ")
      end
      local at = box()
      sent = 0
      vim.o.columns = 141
      vim.api.nvim_exec_autocmds("VimResized", {}) -- a script run with `-l` gets none of its own
      H.eq(shown(), "a.png", "an editor of another size")
      H.eq(box(), at, "... its window has not moved")
      type_words("a")
      H.eq(sent, 1, "... is painted anew: the picture is sent again, once")
      vim.o.columns = 140
      type_words("c.")
      H.eq(shown(), "c.png", "typing that leads to another entry shows that one")
      type_words("zzqq")
      H.eq(shown(), "nothing", "nothing matches: no picture stays")
      type_words("c.")
      H.eq(shown(), "c.png", "... and it is back with its entry")
      type_words("")
      press("<Up><Up>")
      H.eq(shown(), "a.png", "the first one again")

      -- ── dismissed ────────────────────────────────────────────────────────
      press("<Down>")
      handle.close() -- the picture of the second one is still on its way
      H.eq(shown(), "nothing", "the list is gone, and the picture with it")
      H.eq(#floats(), 0, "no window stays")
      H.eq(vim.api.nvim_get_current_win(), before, "back where the user was")
      H.eq(chosen, nil, "nothing was chosen")

      -- ── one, and several marked ──────────────────────────────────────────
      browse.open("path", dir)
      press("<Down>")
      press("<CR>")
      H.eq(shown(), "nothing", "a choice closes the list, too")
      H.eq(chosen, dir .. "/b.png", "<CR> shows the one under the cursor")
      browse.open("path", dir)
      press("<Tab>")
      press("<Tab>")
      press("<CR>")
      H.eq(shown(), "nothing", "... and so do two")
      H.eq(type(chosen) == "table" and table.concat(chosen, " "), dir .. "/a.png " .. dir .. "/b.png", "a gallery")
    end)
    pick.list = list
    if handle then pcall(handle.close) end
    if not ok then error(err, 0) end
  end)

  vim.cmd.stopinsert()
  terminal.draw, terminal.clear, terminal.available = real.draw, real.clear, real.can_draw
  terminal.is_showing = real.is_showing
  images.show, images.gallery = real.show, real.gallery
  vim.o.lines, vim.o.columns = real.lines, real.columns
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
