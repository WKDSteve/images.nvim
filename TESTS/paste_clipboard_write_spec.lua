-- TESTS/paste_clipboard_write_spec.lua — a clipboard read that ends early is no picture.
--
-- `vim.system`, the platform and the found programs are replaced: neither the real clipboard nor
-- a real program is touched.

---@param H table harness from TESTS/harness.lua
return function(H)
  local paste = require("images.paste")
  require("images.config").setup(nil)
  local executable = require("lib.nvim.cross.executable")
  local platform = { "lib.nvim.cross.platform.is_windows", "lib.nvim.cross.platform.is_macos" }
  local real = { system = vim.system, exists = executable.exists, open = io.open }

  local answer
  local function install()
    for _, name in ipairs(platform) do
      real[name] = package.loaded[name]
      package.loaded[name] = function()
        return false
      end
    end
    executable.exists = function(name)
      return name == "wl-paste"
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(_, _, on_exit)
      on_exit(answer)
      return { pid = -1 }
    end
  end
  local function restore()
    vim.system, executable.exists, io.open = real.system, real.exists, real.open
    for _, name in ipairs(platform) do
      package.loaded[name] = real[name]
    end
  end

  ---@param out string
  ---@return boolean|nil ok
  ---@return string|nil err
  local function read(out)
    local done, ok, err
    paste.clipboard_to_file(out, function(o, e)
      done, ok, err = true, o, e
    end)
    vim.wait(1000, function()
      return done
    end, 5)
    H.ok(done, "the read answers")
    return ok, err
  end

  H.tmpdir(function(dir)
    install()
    local passed, failure = pcall(function()
      answer = { code = 0, signal = 0, stdout = "a picture", stderr = "" }
      H.ok(read(dir .. "/fine.png"), "a complete read is a picture")

      answer = { code = 0, signal = 9, stdout = "half a pict", stderr = "" }
      H.falsy(read(dir .. "/killed.png"), "a killed clipboard program (exit code 0, signal 9) is a failure")

      -- a full disk: the write is refused, reported by a return value only
      answer = { code = 0, signal = 0, stdout = "a picture", stderr = "" }
      ---@diagnostic disable-next-line: duplicate-set-field
      io.open = function(path, mode)
        local fd, err = real.open(path, mode)
        if not fd or not path:find("full.png", 1, true) then return fd, err end
        fd:write("half")
        return {
          write = function()
            return nil, "No space left on device"
          end,
          close = function()
            return fd:close()
          end,
        }
      end
      local ok, err = read(dir .. "/full.png")
      H.falsy(ok, "a write the disk refused is a failure")
      H.contains(err or "", "No space left", "...with the reason")
      H.falsy(vim.uv.fs_stat(dir .. "/full.png"), "...and the half file is gone")
    end)
    restore()
    if not passed then error(failure, 0) end
  end)
end
