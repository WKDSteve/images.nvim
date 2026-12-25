-- TESTS/convert_target_spec.lua — a file that already exists where a conversion writes.
--
-- ImageMagick is replaced by a function that writes to the last argument, so the ways a run can
-- end badly are the same on every machine.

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
  ---@param path string
  ---@return string|nil
  local function read(path)
    local fd = io.open(path, "rb")
    if not fd then return nil end
    local text = fd:read("*a")
    fd:close()
    return text
  end

  local real_system, real_has = vim.system, proc.has_magick
  local outcome ---@type { code: integer, body: string }
  local function magick(argv, _, on_exit)
    write(argv[#argv], outcome.body)
    local res = { code = outcome.code, signal = 0, stdout = "", stderr = "improper image header" }
    if on_exit then on_exit(res) end
    return {
      wait = function()
        return res
      end,
    }
  end

  ---@param start fun(cb: fun(a: any, b: any))
  ---@return any a
  ---@return any b
  local function wait_for(start)
    local fired, a, b
    start(function(x, y)
      fired, a, b = true, x, y
    end)
    vim.wait(2000, function()
      return fired
    end, 5)
    H.ok(fired, "the callback runs")
    return a, b
  end

  H.tmpdir(function(dir)
    vim.system = magick
    proc.has_magick = function()
      return true
    end
    local passed, failure = pcall(function()
      write(dir .. "/a.png", "GIF89a a")
      write(dir .. "/b.png", "GIF89a b")
      write(dir .. "/a.pdf", "the finished report")

      -- ── a failed export leaves the PDF that was there ─────────────────────
      outcome = { code = 1, body = "%PDF half" }
      H.falsy((wait_for(function(cb)
        convert.to_pdf(dir .. "/a.png", cb)
      end)), "to_pdf reports the failure")
      H.eq(read(dir .. "/a.pdf"), "the finished report", "to_pdf: the PDF is as it was")
      H.falsy((wait_for(function(cb)
        convert.to_pdf_multi({ dir .. "/a.png", dir .. "/b.png" }, dir .. "/a.pdf", cb)
      end)), "to_pdf_multi reports the failure")
      H.eq(read(dir .. "/a.pdf"), "the finished report", "to_pdf_multi: likewise")

      outcome = { code = 0, body = "%PDF new" }
      local ok, path = wait_for(function(cb)
        convert.to_pdf(dir .. "/a.png", cb)
      end)
      H.ok(ok, "a good run succeeds")
      H.eq(read(path), "%PDF new", "...and replaces it")
      H.eq(#vim.fn.readdir(dir), 3, "no temporary file is left")

      -- ── a target that is write-protected, or a link ───────────────────────
      write(dir .. "/a.scaled.png", "protected")
      vim.uv.fs_chmod(dir .. "/a.scaled.png", 292) -- 0444
      outcome = { code = 0, body = "scaled" }
      if not vim.uv.fs_access(dir .. "/a.scaled.png", "W") then -- root may write everything
        local out, err = wait_for(function(cb)
          convert.resize(dir .. "/a.png", "50%", cb)
        end)
        H.falsy(out, "a write-protected target is not replaced")
        H.contains(err or "", "write-protected", "...and the message says so")
        H.eq(read(dir .. "/a.scaled.png"), "protected", "...it is as it was")
      end
      vim.uv.fs_chmod(dir .. "/a.scaled.png", 420)
      vim.uv.fs_unlink(dir .. "/a.scaled.png")
      write(dir .. "/elsewhere.png", "old")
      if vim.uv.fs_symlink(dir .. "/elsewhere.png", dir .. "/a.scaled.png") then
        wait_for(function(cb)
          convert.resize(dir .. "/a.png", "50%", cb)
        end)
        H.eq(read(dir .. "/elsewhere.png"), "scaled", "a linked target is written where the link points")
      end
    end)
    vim.system, proc.has_magick = real_system, real_has
    if not passed then error(failure, 0) end
  end)
end
