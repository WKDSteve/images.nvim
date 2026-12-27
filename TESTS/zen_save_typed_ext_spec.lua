-- TESTS/zen_save_typed_ext_spec.lua — the name typed for `gs` gets the extension of what is written.

---@param H table harness from TESTS/harness.lua
return function(H)
  local stubbed = {
    "images.anchor",
    "images.terminal",
    "images.guard",
    "images.info",
    "images.convert",
    "lib.nvim.cross.executable",
    "lib.nvim.cross.copy_image_to_clipboard",
    "lib.nvim.notify",
    "images.zen",
  }
  local saved = {}
  for _, name in ipairs(stubbed) do
    saved[name] = package.loaded[name]
  end

  package.loaded["images.anchor"] = nil
  local real_anchor = require("images.anchor")
  package.loaded["images.anchor"] = setmetatable({ draw = function() end }, { __index = real_anchor })
  package.loaded["images.terminal"] = {
    clear = function() end,
    capability = function()
      return { ok = true }
    end,
  }
  package.loaded["images.guard"] = { check = function() end }
  package.loaded["images.info"] = {
    collect = function()
      return nil
    end,
  }
  -- Synchronous by default; with `defer_crops` the cut finishes only when the spec calls
  -- `finish_all()` -- the real one is asynchronous, which is where overlapping saves race.
  local crops, pending, defer_crops = {}, {}, false
  local function write_png(out, spec)
    local w, h = spec:match("^(%d+)x(%d+)")
    vim.fn.mkdir(vim.fs.dirname(out), "p")
    local fd = assert(io.open(out, "wb"))
    fd:write(require("images.testcard").build(tonumber(w), tonumber(h)))
    fd:close()
  end
  package.loaded["images.convert"] = {
    crop = function(src, spec, out, opts, on_done)
      crops[#crops + 1] = { src = src, spec = spec, out = out, opts = opts }
      if defer_crops then
        pending[#pending + 1] = function()
          write_png(out, spec)
          on_done(out, nil)
        end
        return
      end
      write_png(out, spec)
      on_done(out, nil)
    end,
  }
  local function finish_all()
    local now = pending
    pending = {}
    for _, f in ipairs(now) do
      f()
    end
  end
  local has_magick = true
  package.loaded["lib.nvim.cross.executable"] = {
    exists = function(bin)
      return bin == "magick" and has_magick
    end,
  }
  local copied = {}
  package.loaded["lib.nvim.cross.copy_image_to_clipboard"] = setmetatable({}, {
    __call = function(_, path, on_done)
      copied[#copied + 1] = path
      if on_done then on_done(true, nil) end
    end,
  })
  local infos = {}
  local real_notify = saved["lib.nvim.notify"] or require("lib.nvim.notify")
  package.loaded["lib.nvim.notify"] = setmetatable({
    create = function(...)
      local n = real_notify.create(...)
      return setmetatable({
        info = function(msg)
          infos[#infos + 1] = msg
        end,
        warn = function(msg)
          infos[#infos + 1] = "warn: " .. msg
        end,
      }, { __index = n })
    end,
  }, { __index = real_notify })
  package.loaded["images.zen"] = nil
  local zen = require("images.zen")
  local vp = require("images.viewport")

  local function settle()
    vim.wait(20, function()
      return false
    end, 5)
  end
  local zen_cfg = require("images.config").get().display.zen
  local saved_save = vim.deepcopy(zen_cfg.save)

  H.tmpdir(function(dir)
    local file = dir .. "/shot.png"
    local fd = assert(io.open(file, "wb"))
    fd:write(require("images.testcard").build(600, 300))
    fd:close()

    H.ok(zen.open(file), "zen opens")
    settle()

    -- `gs` writes a PNG, whatever name is typed
    zen.zoom(2)
    settle()
    zen_cfg.save = { ask = true }
    local real_input = vim.ui.input
    for typed, written in pairs({ ["part.jpg"] = "part.png", ["api.v2"] = "api.v2.png", ["b.PNG"] = "b.PNG" }) do
      vim.ui.input = function(_, cb)
        cb(typed)
      end
      zen.save()
      H.ok(vim.uv.fs_stat(dir .. "/" .. written) ~= nil, typed .. " is written as " .. written)
    end
    H.falsy(vim.uv.fs_stat(dir .. "/part.jpg"), "no PNG under another extension")
    vim.ui.input = real_input
    zen.close()
  end)

  zen_cfg.save = saved_save
  for _, name in ipairs(stubbed) do
    package.loaded[name] = saved[name]
  end
end
