-- TESTS/info_async_spec.lua — `:Image info` does not hold the editor while ImageMagick identifies the file.
--
-- `vim.system` is a stand-in: `wait()` throws, so a blocking path fails loudly, and the spec answers `identify` by
-- hand, so it says what the user does in between.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images = require("images")
  local executable = require("lib.nvim.cross.executable")
  local real = {
    system = vim.system,
    exists = executable.exists,
    notify = vim.notify,
    kit = package.loaded["ui.kit"],
  }
  local calls, said, viewed = {}, {}, {}
  vim.system = function(argv, _, on_exit)
    calls[#calls + 1] = { argv = argv, on_exit = on_exit }
    return {
      wait = function()
        error(":Image info must not wait for " .. tostring(argv[1]))
      end,
      kill = function() end,
    }
  end
  executable.exists = function(name)
    return name == "magick" or real.exists(name)
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  package.loaded["ui.kit"] = {
    viewer = function(opts)
      viewed[#viewed + 1] = table.concat(opts.message, "\n")
    end,
  }

  ---@param done fun(): boolean
  local function await(done)
    H.ok(vim.wait(5000, done, 10), "the answer arrives")
  end

  local function identify(call)
    call.on_exit({ code = 0, signal = 0, stdout = "PNG 160 48", stderr = "" })
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    local fixture = vim.fs.normalize(vim.fn.getcwd() .. "/TESTS/sheets/fixtures/hello.png")
    local function copy(name)
      local target = dir .. "/" .. name
      assert(vim.uv.fs_copyfile(fixture, target))
      return target
    end

    -- ── asked, answered later ──────────────────────────────────────────────
    local first = copy("first.png")
    H.eq(images.info(first), true, "asked")
    H.eq(#calls, 1, "one identify")
    H.eq(#viewed, 0, "nothing to show yet")
    identify(calls[1])
    await(function()
      return #viewed == 1
    end)
    H.contains(viewed[1], "PNG 160x48", "format and size")

    -- ── known already: at once, without a process ──────────────────────────
    images.info(first)
    H.eq(#viewed, 2, "shown at once")
    H.eq(#calls, 1, "no second identify")

    -- ── the user has gone elsewhere: said, no window over them ─────────────
    images.info(copy("second.png"))
    vim.cmd("new")
    local win = vim.api.nvim_get_current_win()
    said = {}
    identify(calls[2])
    await(function()
      return #said == 1
    end)
    H.contains(said[1], "PNG 160x48", "the answer is said")
    H.eq(#viewed, 2, "no window")
    H.eq(vim.api.nvim_get_current_win(), win, "the focus stays")
    vim.cmd("close!")

    -- ── only the newest question is answered ───────────────────────────────
    images.info(copy("third.png"))
    images.info(copy("fourth.png"))
    said = {}
    identify(calls[3])
    vim.wait(100)
    H.eq(#viewed + #said, 2, "the older answer is dropped")
    identify(calls[4])
    await(function()
      return #viewed == 3
    end)
    H.contains(viewed[3], "fourth.png", "the newest file")
  end)

  vim.system, executable.exists, vim.notify = real.system, real.exists, real.notify
  package.loaded["ui.kit"] = real.kit
  if not passed then error(failure, 0) end
end
