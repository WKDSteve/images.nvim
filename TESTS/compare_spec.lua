-- TESTS/compare_spec.lua — `:Image compare`, only the safely testable part.
--
-- `M.open()`'s success path opens a real `ui.kit.compare` SEARCH->MARKED->
-- COMPARE flow and draws into it — that stays unchecked, like every draw path
-- in this suite (see redact_spec.lua/zen_spec.lua). What is testable, and
-- what matters here, is the guard in front of it: unlike `images.browse`
-- (`:Image list`, snacks first, `ui.kit.select`/`vim.ui.select` after) there
-- is no fallback UI for a two-image comparison, so a missing ui.nvim has to
-- degrade to a clean message rather than the uncaught `module 'ui.kit' not
-- found` error this used to raise (confirmed by reverting the fix locally:
-- `pcall(compare.open, ...)` came back `false` with exactly that error).
--
-- ui.nvim is not on this suite's runtimepath (only the test sheets add it, see
-- TESTS/minimal_init.lua), which makes this environment the every-CI-run regression
-- case for free -- no stubbing required to exercise the missing-dependency
-- path for real.

---@param H table harness from TESTS/harness.lua
return function(H)
  require("images.config").setup(nil)
  local compare = require("images.compare")

  H.ok(not pcall(require, "ui.kit"), "sanity: this suite runs without ui.nvim on the runtimepath")

  -- ── fewer than two images: a clean message, before ui.kit is ever touched ─
  H.tmpdir(function(dir)
    H.write(dir .. "/a.png", "x")
    local ok = pcall(compare.open, "path", dir)
    H.ok(ok, "with only one image, open() reports and returns rather than erroring")
  end)

  -- ── two or more images, ui.kit unavailable: no crash (the regression) ────
  H.tmpdir(function(dir)
    H.write(dir .. "/a.png", "x")
    H.write(dir .. "/b.png", "x")
    local ok, err = pcall(compare.open, "path", dir)
    H.ok(ok, "BUG (fixed): open() used to raise \"module 'ui.kit' not found\" here instead of degrading -- " .. tostring(err))
  end)

  -- ── dimensions come from the file header, never from a blocking process ─
  -- (`on_compare` used to run `info.collect` twice: two synchronous `magick identify`)
  local function be32(n)
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
  end
  local function png(w, h)
    return "\137PNG\r\n\26\n" .. be32(13) .. "IHDR" .. be32(w) .. be32(h) .. "\8\6\0\0\0"
  end
  H.tmpdir(function(dir)
    H.write(dir .. "/small.png", png(100, 100))
    H.write(dir .. "/big.png", png(400, 400))
    local info = require("images.info")
    local real_collect, real_async, real_system = info.collect, info.collect_async, vim.system
    local spawned = 0
    info.collect = function()
      spawned = spawned + 1
      error("blocking info.collect must not be called")
    end
    info.collect_async = function()
      spawned = spawned + 1
    end
    vim.system = function()
      spawned = spawned + 1
      error("no process may start for two PNGs")
    end
    local got
    local ok, err = pcall(compare.measure, dir .. "/small.png", dir .. "/big.png", function(r)
      got = r
    end)
    info.collect, info.collect_async, vim.system = real_collect, real_async, real_system
    H.ok(ok, "measure() of two PNGs does not error -- " .. tostring(err))
    H.eq(spawned, 0, "two PNGs start no process")
    H.ok(got ~= nil, "the result arrives synchronously for header-readable files")
    H.ok(got and got.a < got.b, "the smaller image gets the smaller factor")

    -- no header (SVG): the async probe is used, `collect` (blocking) never
    H.write(dir .. "/v.svg", "<svg/>")
    local asked = {}
    info.collect = function()
      error("blocking info.collect must not be called")
    end
    info.collect_async = function(path, cb)
      asked[#asked + 1] = path
      cb({ width = 10, height = 10 })
    end
    local res
    local ok2, err2 = pcall(compare.measure, dir .. "/v.svg", dir .. "/big.png", function(r)
      res = r
    end)
    info.collect, info.collect_async = real_collect, real_async
    H.ok(ok2, "measure() with an SVG does not error -- " .. tostring(err2))
    H.eq(#asked, 1, "only the SVG goes through collect_async")
    H.ok(res ~= nil, "the SVG pair is scaled once the probe answers")
  end)

  -- ── an invalid root is still a clean message ──────────────────────────────
  local ok = pcall(compare.open, "path", "")
  H.ok(ok, "an empty path scope does not error either")
end
