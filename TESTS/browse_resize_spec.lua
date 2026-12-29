-- TESTS/browse_resize_spec.lua — the picture of `:Image pickers` in an editor of another size: Neovim paints the screen
-- anew, over the picture, and the list does not ask for it again.
--
-- The real list of lib.nvim, whether it tells `on_move` or not. Only the terminal is a stand-in.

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
    lines = vim.o.lines,
    columns = vim.o.columns,
    wait = browse.RESIZE_WAIT_MS,
  }
  browse.RESIZE_WAIT_MS = 200 -- wide enough for a slow machine
  local showing, sent, handle = false, {}, nil ---@type boolean, string[], table|nil
  terminal.available = function()
    return true
  end
  terminal.is_showing = function()
    return showing
  end
  terminal.draw = function(path)
    showing = true
    sent[#sent + 1] = vim.fs.basename(path)
    return true
  end
  terminal.clear = function()
    showing = false
  end
  pick.list = function(opts)
    handle = real.list(opts)
    return handle
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false } })
  vim.o.lines, vim.o.columns = 40, 140

  --- What is sent while `fn` runs and until everything late has come.
  ---@param fn fun()
  ---@return string names
  local function sends(fn)
    sent = {}
    fn()
    vim.wait(browse.RESIZE_WAIT_MS + 150)
    return table.concat(sent, " ")
  end
  --- A script run with `-l` gets no `VimResized` of its own.
  ---@param columns integer
  local function resize(columns)
    vim.o.columns = columns
    vim.api.nvim_exec_autocmds("VimResized", {})
  end
  local before = 0 -- what lists of an earlier spec have left, whose stand-in never closed them
  ---@return integer
  local function watchers()
    return #vim.tbl_filter(function(cmd)
      return (cmd.desc or ""):find("images.browse:", 1, true) == 1
    end, vim.api.nvim_get_autocmds({ event = "VimResized" })) - before
  end
  before = watchers()
  ---@param words string
  local function type_words(words)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { words })
    vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
    vim.wait(200)
  end
  ---@param keys string
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir)))
    for _, name in ipairs({ "a", "b" }) do
      H.write(("%s/%s.png"):format(dir, name), require("images.testcard").build(64, 36))
    end
    local function open()
      browse.open("path", dir)
    end

    H.eq(sends(open), "a.png", "the list shows the first picture")
    H.eq(watchers(), 1, "... and watches the size of the editor")

    -- ── another size, without a key ────────────────────────────────────────
    H.eq(
      sends(function()
        resize(141)
      end),
      "a.png",
      "another size: the picture is sent again, without a key"
    )
    H.eq(
      sends(function()
        resize(142)
        vim.wait(1)
        resize(141)
      end),
      "a.png",
      "there and back: the screen was painted anew all the same"
    )
    H.eq(
      sends(function()
        for columns = 142, 149 do
          resize(columns)
          vim.wait(40)
        end
      end),
      "a.png",
      "dragging the edge, for longer than the wait, sends it once"
    )
    H.eq(
      sends(function()
        resize(150)
        press("<Down>")
      end),
      "b.png",
      "a move in between: the picture of the new entry, once"
    )
    H.eq(watchers(), 1, "still one watcher")

    -- ── no match ───────────────────────────────────────────────────────────
    type_words("zzqq")
    H.eq(assert(handle).current(), nil, "nothing matches")
    H.eq(
      sends(function()
        resize(151)
      end),
      "",
      "no entry: nothing is drawn"
    )
    H.eq(
      sends(function()
        type_words("b.")
      end),
      "b.png",
      "the entry is back, and its picture"
    )

    -- ── every end of the list ──────────────────────────────────────────────
    H.eq(
      sends(function()
        resize(152)
        assert(handle).close()
      end),
      "",
      "closed before the picture came: it does not come"
    )
    H.eq(watchers(), 0, "closed: nothing watches")
    for what, leave in pairs({
      ["<Esc>"] = function()
        press("<Esc>")
        if not handle.is_closed or not handle.is_closed() then press("<Esc>") end
      end,
      [":quit"] = function()
        vim.cmd("stopinsert | quit")
      end,
      ["<CR>"] = function()
        local images = require("images")
        local show = images.show
        images.show = function() end
        press("<CR>")
        images.show = show
      end,
    }) do
      open()
      vim.wait(30)
      H.eq(watchers(), 1, what .. ": watched")
      leave()
      vim.wait(30)
      H.eq(watchers(), 0, what .. ": nothing watches any more")
    end
  end)

  if handle then pcall(handle.close) end
  vim.cmd.stopinsert()
  pick.list = real.list
  terminal.draw, terminal.clear, terminal.available = real.draw, real.clear, real.available
  terminal.is_showing = real.is_showing
  browse.RESIZE_WAIT_MS = real.wait
  vim.o.lines, vim.o.columns = real.lines, real.columns
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
