-- TESTS/convert_cache_spec.lua — a cache entry is complete or it is not there.
--
-- ImageMagick is replaced by a function that writes to the last argument.

---@param H table harness from TESTS/harness.lua
return function(H)
  local convert = require("images.convert")
  local proc = require("images.proc")
  require("images.config").setup(nil)

  ---@param path string
  ---@param text string
  local function write(path, text)
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end
  ---@param path string|nil
  ---@return string|nil
  local function read(path)
    local fd = path and io.open(path, "rb")
    if not fd then return nil end
    local text = fd:read("*a")
    fd:close()
    return text
  end

  local real_system, real_has = vim.system, proc.has_magick
  local on_wait ---@type fun(target: string)
  proc.has_magick = function()
    return true
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv)
    write(argv[#argv], "half")
    return {
      wait = function()
        on_wait(argv[#argv])
        return { code = 0, signal = 0, stdout = "", stderr = "" }
      end,
    }
  end

  H.tmpdir(function(dir)
    local passed, failure = pcall(function()
      -- ── Neovim goes away in the middle of a conversion ────────────────────
      write(dir .. "/a.svg", "<svg/>")
      on_wait = function()
        error("gone")
      end
      pcall(convert.to_png, dir .. "/a.svg")
      on_wait = function(target)
        write(target, "complete")
      end
      H.eq(read(convert.to_png(dir .. "/a.svg")), "complete", "the half picture is not served afterwards")

      -- ── two Neovims shrink the same photo at once ─────────────────────────
      write(dir .. "/photo.png", "GIF89a photo")
      local other
      on_wait = function(target)
        on_wait = function(theirs)
          write(theirs, "complete")
        end
        other = convert.shrink(dir .. "/photo.png", 100)
        write(target, "complete")
      end
      local mine, err = convert.shrink(dir .. "/photo.png", 100)
      H.eq(read(other), "complete", "the other one gets its picture")
      H.eq(read(mine), "complete", "...and so does this one: " .. tostring(err))
      local dir_shrunk = vim.fs.dirname(assert(mine))
      H.eq(#vim.fn.glob(dir_shrunk .. "/*.tmp*", true, true), 0, "no temporary file is left")
    end)
    vim.system, proc.has_magick = real_system, real_has
    if not passed then error(failure, 0) end
  end)
end
