-- TESTS/view_lifetime_spec.lua — the gallery window and the zen window beside what else happens to their window.
--
-- `:edit` in one of them wipes its buffer while the window stays: no answer of a download may write there any more.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, board, zen = require("images"), require("images.board"), require("images.zen")
  local remote, terminal, config = require("images.remote"), require("images.terminal"), require("images.config")
  local real =
    { fetch = remote.fetch, draw = terminal.draw, clear = terminal.clear, notify = vim.notify, can_draw = terminal.available }
  local asked, screen, said = {}, {}, {}
  remote.fetch = function(url, on_done)
    local call = { url = url, answer = on_done }
    asked[#asked + 1] = call
    return {
      cancel = function()
        call.cancelled = true
      end,
    }
  end
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  terminal.draw = function(path)
    screen[#screen + 1] = vim.fs.basename(path)
    return true
  end
  terminal.clear = function()
    screen = {}
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false, remote = { enabled = true } } })

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(dir)
    H.write(dir .. "/a.png", require("images.testcard").build(64, 36))
    local a, X = dir .. "/a.png", "https://h.example/x.png"
    local views = {
      gallery = function()
        images.gallery({ X, a })
        vim.api.nvim_feedkeys(vim.keycode("<CR>"), "x", false)
        return board
      end,
      zen = function()
        zen.open(X)
        return zen
      end,
    }

    -- ── another buffer in the window while its picture loads ───────────────
    ---@param name string
    ---@param early boolean the answer comes before anything queued has run
    local function replaced(name, early)
      asked, said = {}, {}
      local view = views[name]()
      vim.wait(30)
      local win = vim.api.nvim_get_current_win()
      H.eq(#asked, 1, name .. ": the picture is asked for")
      vim.cmd("enew")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "the user's text" })
      if early then asked[1].answer(nil, "too late") end
      vim.api.nvim_exec_autocmds("VimResized", {})
      vim.wait(30)
      H.ok(early or asked[1].cancelled, name .. ": the download is stopped")
      H.falsy(view.is_open(), name .. ": it is over")
      asked[1].answer(a)
      vim.wait(30)
      H.eq(#screen, 0, name .. ": a late answer draws nothing")
      H.eq(table.concat(said, "\n"), "", name .. ": ... and nothing is reported")
      H.ok(vim.api.nvim_win_is_valid(win), name .. ": the window with the user's buffer stays")
      images.clear()
      H.ok(vim.api.nvim_win_is_valid(win), name .. ": ... also after :Image clear")
      H.eq(vim.api.nvim_get_current_line(), "the user's text", name .. ": ... as it was")
      vim.bo.modified = false
      vim.api.nvim_win_close(win, true)
    end
    for name in pairs(views) do
      replaced(name, true)
      replaced(name, false)
    end

    -- ── :Image show just before: its clearing at the next cursor movement ──
    views.zen = function()
      zen.open(a)
      return zen
    end
    for name, open in pairs(views) do
      images.show(a)
      H.eq(#screen, 1, name .. ": a picture is shown in passing")
      open()
      vim.wait(30)
      H.eq(#screen, 1, name .. ": the view shows its own")
      for _, event in ipairs({ "CursorMoved", "InsertEnter", "WinScrolled" }) do
        vim.api.nvim_exec_autocmds(event, {})
      end
      H.eq(#screen, 1, name .. ": ... and keeps it when the cursor moves")
      images.clear()
    end
  end)
  board.close()
  zen.close()
  remote.fetch, terminal.draw, terminal.clear, vim.notify = real.fetch, real.draw, real.clear, real.notify
  terminal.available = real.can_draw
  config.setup(nil)
  if not passed then error(failure, 0) end
end
