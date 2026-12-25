-- TESTS/health_gopath_spec.lua — `:checkhealth images` says whether gopath.nvim is there: without it
-- `display.gopath_fallback` finds nothing, and nothing else says so.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local health = require("images.health")
  local real = vim.health
  local loaded, preload = package.loaded["gopath.resolve"], package.preload["gopath.resolve"]

  local lazy = package.loaded["lazy.core.config"]
  local asked = 0

  ---@param present boolean
  ---@param unloaded? boolean lazy.nvim lists gopath.nvim and has not loaded it
  ---@return string
  local function said(present, unloaded)
    local out = {}
    asked = 0
    if unloaded then package.loaded["lazy.core.config"] = { plugins = { ["gopath.nvim"] = { dir = vim.uv.cwd() } } } end
    local function spy(level)
      return function(msg)
        out[#out + 1] = level .. ": " .. msg
      end
    end
    package.loaded["gopath.resolve"] = nil
    package.preload["gopath.resolve"] = function()
      asked = asked + 1
      assert(present, "gopath.nvim is not installed in this spec")
      return {}
    end
    vim.health = { ok = spy("ok"), warn = spy("warn"), info = spy("info"), error = spy("error") }
    local ok, err = pcall(health.check_gopath)
    vim.health = real
    package.loaded["lazy.core.config"] = lazy
    package.loaded["gopath.resolve"], package.preload["gopath.resolve"] = loaded, preload
    if not ok then error(err, 0) end
    return table.concat(out, "\n")
  end

  local absent = said(false)
  H.eq(absent:match("^%a+"), "info", "without gopath.nvim: information")
  H.contains(absent, "display.gopath_fallback", "... naming the option that does nothing")
  H.eq(said(true):match("^%a+"), "ok", "with it: ok")
  H.eq(said(true, true):match("^%a+"), "ok", "not loaded yet: installed all the same")
  H.eq(asked, 0, "... and still not loaded")
end
