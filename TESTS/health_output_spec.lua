-- TESTS/health_output_spec.lua — `:checkhealth images` on a Neovim that cannot send a picture.
--
-- 0.11 is supported and has no `nvim_ui_send`: a warning. From 0.12 on it belongs there: an error.
-- The version and the function are replaced, so both cases are checked on every Neovim.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local health = require("images.health")
  local real = { health = vim.health, has = vim.fn.has, send = vim.api.nvim_ui_send }

  --- What the check says, one line per message, its level first.
  ---@param has_012 integer
  ---@param send function|nil
  ---@return string
  local function said(has_012, send)
    local out = {}
    local function spy(level)
      return function(msg, advice)
        out[#out + 1] = level .. ": " .. msg .. " | " .. table.concat(advice or {}, " ")
      end
    end
    vim.health = { ok = spy("ok"), warn = spy("warn"), info = spy("info"), error = spy("error") }
    vim.fn.has = function(what)
      return what == "nvim-0.12" and has_012 or real.has(what)
    end
    vim.api.nvim_ui_send = send
    local ok, err = pcall(health.check_output)
    vim.health, vim.fn.has, vim.api.nvim_ui_send = real.health, real.has, real.send
    if not ok then error(err, 0) end
    return table.concat(out, "\n")
  end

  local old = said(0, nil)
  H.eq(old:match("^%a+"), "warn", "Neovim 0.11 without nvim_ui_send: a warning")
  H.contains(old, "pictures are drawn from Neovim 0.12 on", "... that says from which version on")
  H.falsy(old:find("error: ", 1, true), "... and no error")

  local broken = said(1, nil)
  H.eq(broken:match("^%a+"), "error", "Neovim 0.12 without it: an error")
  H.contains(broken, "`nvim_ui_send` is missing", "... that names the function")
  H.falsy(broken:find("warn: ", 1, true), "... and no warning")

  H.eq(said(1, function() end):match("^%a+"), "ok", "with it: ok")
end
