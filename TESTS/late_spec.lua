-- TESTS/late_spec.lua — `images.late`: in which modes a window may still open for a late answer.
--
-- `nvim_get_mode` is a stand-in: a spec cannot leave an operator pending while it asks.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local may_open = require("images.late").watch()
  local real = vim.api.nvim_get_mode

  local passed, failure = pcall(function()
    ---@param mode string
    ---@param blocking boolean
    ---@return boolean
    local function asked_in(mode, blocking)
      vim.api.nvim_get_mode = function()
        return { mode = mode, blocking = blocking }
      end
      return may_open()
    end

    H.eq(asked_in("n", false), true, "normal mode")
    H.eq(asked_in("nt", false), true, "normal mode of a terminal buffer")
    H.eq(asked_in("no", false), false, "a motion is waited for")
    H.eq(asked_in("niI", false), false, "the one command of <C-o>")
    H.eq(asked_in("n", true), false, "a key is waited for")
    H.eq(asked_in("i", false), false, "insert mode")
    H.eq(asked_in("v", false), false, "visual mode")
  end)

  vim.api.nvim_get_mode = real
  if not passed then error(failure, 0) end
end
