-- TESTS/picker_late_draw_spec.lua — a preview the selection has already left.
--
-- The write to the terminal is replaced; the real deferred path in between runs.

---@param H table harness from TESTS/harness.lua
return function(H)
  local picker, terminal = require("images.integrations.picker"), require("images.terminal")
  require("images.config").setup({ display = { assume_supported = true } })
  local real_draw, real_clear = terminal.draw, terminal.clear
  local drawn = {} ---@type string[]
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.draw = function(file)
    drawn[#drawn + 1] = vim.fs.basename(file)
    return true
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.clear = function() end

  H.tmpdir(function(dir)
    local passed, failure = pcall(function()
      for _, name in ipairs({ "a.png", "b.png" }) do
        local fd = assert(io.open(dir .. "/" .. name, "wb"))
        fd:write("x")
        fd:close()
      end
      local win = vim.api.nvim_get_current_win()

      picker.preview(win, dir .. "/a.png")
      vim.wait(50)
      H.eq(table.concat(drawn, ","), "a.png", "a preview that is still wanted is drawn")

      drawn = {}
      picker.preview(win, dir .. "/a.png")
      picker.clear()
      vim.wait(50)
      H.eq(#drawn, 0, "after clear() (the selection is on a text entry) nothing is drawn")

      picker.preview(win, dir .. "/a.png")
      picker.preview(win, dir .. "/b.png")
      vim.wait(50)
      H.eq(table.concat(drawn, ","), "b.png", "only the newest of two previews is drawn")
    end)
    terminal.draw, terminal.clear = real_draw, real_clear
    require("images.config").setup(nil)
    if not passed then error(failure, 0) end
  end)
end
