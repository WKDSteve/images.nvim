-- TESTS/remote_show_spec.lua — a remote image whose download ends late.
--
-- The download and the drawing are replaced: what is checked is which answer still draws.

---@param H table harness from TESTS/harness.lua
return function(H)
  local images = require("images")
  local remote, terminal = require("images.remote"), require("images.terminal")
  require("images.config").setup({ display = { remote = { enabled = true }, assume_supported = true, clear_events = {} } })

  local pending = {} ---@type table<string, fun()>
  local drawn = {} ---@type string[]
  local real_fetch, real_draw, real_available = remote.fetch, terminal.draw, terminal.available
  ---@diagnostic disable-next-line: duplicate-set-field
  remote.fetch = function(url, on_done)
    pending[url] = function()
      on_done("/cache/" .. url:match("[^/]+$"), nil)
    end
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  terminal.draw = function(file)
    drawn[#drawn + 1] = vim.fs.basename(file)
    return true
  end

  ---@return string
  local function take()
    local out = table.concat(drawn, ",")
    drawn = {}
    return out
  end
  local function url(name)
    return "https://example.com/" .. name
  end

  local passed, failure = pcall(function()
    vim.cmd("enew")
    local win = vim.api.nvim_get_current_win()

    images.show(url("a.png"))
    pending[url("a.png")]()
    H.eq(take(), "a.png", "a download that ends in place is drawn")

    images.show(url("a.png"))
    vim.cmd("new")
    pending[url("a.png")]()
    H.eq(take(), "", "another window is the current one by then: nothing is drawn into it")
    vim.cmd("close")
    vim.api.nvim_set_current_win(win)

    images.show(url("slow.png"))
    images.show(url("new.png"))
    pending[url("new.png")]()
    pending[url("slow.png")]()
    H.eq(take(), "new.png", "an older download does not cover the newer picture")

    images.show(url("a.png"))
    images.clear()
    pending[url("a.png")]()
    H.eq(take(), "", ":Image clear also drops a picture that is still on its way")
  end)
  remote.fetch, terminal.draw, terminal.available = real_fetch, real_draw, real_available
  require("images.config").setup(nil)
  if not passed then error(failure, 0) end
end
