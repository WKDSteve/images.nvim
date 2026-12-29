-- TESTS/hover_float_spec.lua — window size arithmetic for the hover float.
--
-- The same restraint as zen_spec.lua: `M.dimensions` is pure arithmetic over
-- `vim.o.columns`/`vim.o.lines` without opening a window — testable. The
-- drawing itself (`images.terminal.draw`, triggered by a real `M.open()`)
-- stays unchecked, as everywhere in this suite.

---@param H table harness from TESTS/harness.lua
return function(H)
  local hover_float = require("images.hover_float")

  -- ── Within the editor size: max_cols/max_rows win unchanged ──────────────
  ---@diagnostic disable-next-line: missing-fields
  local w, h = hover_float.dimensions({ max_cols = 40, max_rows = 15 })
  H.eq(w, 40, "a width below the editor size stays unchanged")
  H.eq(h, 15, "a height below the editor size stays unchanged")

  -- ── Larger than the editor: capped to the editor size minus a margin ─────
  ---@diagnostic disable-next-line: missing-fields
  w, h = hover_float.dimensions({ max_cols = vim.o.columns * 10, max_rows = vim.o.lines * 10 })
  H.eq(w, math.max(1, vim.o.columns - 4), "the width is capped to the editor width")
  H.eq(h, math.max(1, vim.o.lines - 4), "the height is capped to the editor height")

  -- ── Never smaller than 1 cell ────────────────────────────────────────────
  ---@diagnostic disable-next-line: missing-fields
  w, h = hover_float.dimensions({ max_cols = 1, max_rows = 1 })
  H.ok(w >= 1, "the width is never 0")
  H.ok(h >= 1, "the height is never 0")

  -- ── No window open: is_open/close are safe no-ops ────────────────────────
  H.falsy(hover_float.is_open(), "no hover float is open")
  hover_float.close() -- must not fail
  H.falsy(hover_float.is_open(), "close() stays a no-op without an open window")

  -- ── Closed before the deferred draw: nothing is drawn, nothing is said ────
  local terminal, notifier = require("images.terminal"), require("lib.nvim.notify")
  local real_draw, real_clear, real_create = terminal.draw, terminal.clear, notifier.create
  local draws, said = 0, {}
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.draw = function()
    draws = draws + 1
    return true
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.clear = function() end
  ---@diagnostic disable-next-line: duplicate-set-field
  notifier.create = function()
    local function say(msg)
      said[#said + 1] = msg
    end
    return { info = say, warn = say, error = say }
  end
  local passed, failure = pcall(H.tmpdir, function(dir)
    local file = dir .. "/a.png"
    H.write(file, "x")
    H.ok(hover_float.open(file), "the float opens")
    hover_float.close()
    vim.wait(50)
    H.eq(table.concat(said, "; "), "", "closing it at once is no error")
    H.eq(draws, 0, "...and draws nothing")
    H.ok(hover_float.open(file), "the float opens again")
    vim.wait(50)
    H.eq(draws, 1, "an open one is drawn into")
    hover_float.close()

    if vim.fn.exists("&winborder") == 1 then
      local saved, seen = vim.o.winborder, {}
      for _, option in ipairs({ "", "double" }) do
        vim.o.winborder = option
        hover_float.open(file)
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          local config = vim.api.nvim_win_get_config(win)
          if config.relative ~= "" then seen[#seen + 1] = config.border[1] end
        end
        hover_float.close()
      end
      vim.o.winborder = saved
      H.eq(table.concat(seen, " "), "╭ ╔", "the border is ours until 'winborder' is set")
    end
  end)
  terminal.draw, terminal.clear, notifier.create = real_draw, real_clear, real_create
  if not passed then error(failure, 0) end
end
