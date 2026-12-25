-- TESTS/same_second_spec.lua — a picture saved twice within one second is a new picture.
--
-- Every cache keyed by a file's version is asked before and after a second save that changes neither the
-- length nor the whole seconds of the modification time. ImageMagick and the terminal are replaced.

---@param H table harness from TESTS/harness.lua
return function(H)
  local proc = require("images.proc")
  require("images.config").setup(nil)

  ---@param path string
  ---@param bytes string
  ---@param fraction number the part of the second it is saved at
  local function save(path, bytes, fraction)
    local fd = assert(io.open(path, "wb"))
    fd:write(bytes)
    fd:close()
    assert(vim.uv.fs_utime(path, 1700000000 + fraction, 1700000000 + fraction))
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
  --- A PNG header of that size: as long for every number.
  ---@param width integer
  ---@return string
  local function png(width)
    return "\137PNG\r\n\26\n\0\0\0\rIHDR\0\0\0" .. string.char(width) .. "\0\0\0\50\8\2\0\0\0"
  end

  local anchor, convert, blocks = require("images.anchor"), require("images.convert"), require("images.blocks")
  local terminal, ascii, zen = require("images.terminal"), require("images.ascii"), require("images.zen")
  local real = {
    system = vim.system,
    has = proc.has_magick,
    draw = anchor.draw,
    crop = convert.crop,
    capability = terminal.capability,
    available = blocks.available,
    sample = blocks.sample_async,
  }

  local ok, failure = pcall(H.tmpdir, function(dir)
    proc.has_magick = function()
      return true
    end
    -- the "converted" picture is a copy of the source
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(argv)
      for _, arg in ipairs(argv) do
        local source = arg:gsub("%[0%]$", ""):gsub("^%a%a+:", "")
        local mine = vim.startswith(source, dir) or vim.startswith(source, require("images.cache").root())
        if mine and source ~= argv[#argv] then vim.uv.fs_copyfile(source, argv[#argv]) end
      end
      return {
        wait = function()
          return { code = 0, signal = 0, stdout = "", stderr = "" }
        end,
      }
    end

    -- ── the caches on disk ────────────────────────────────────────────────
    local svg = dir .. "/a.svg"
    save(svg, "<svg>1</svg>", 0.25)
    H.eq(read(convert.to_png(svg)), "<svg>1</svg>", "svg: converted")
    save(svg, "<svg>2</svg>", 0.75)
    H.eq(read(convert.to_png(svg)), "<svg>2</svg>", "svg: the second save is converted again")

    local photo = dir .. "/photo.png"
    save(photo, "GIF89a 1", 0.25)
    H.eq(read(convert.shrink(photo, 100)), "GIF89a 1", "shrunk: made")
    save(photo, "GIF89a 2", 0.75)
    H.eq(read(convert.shrink(photo, 100)), "GIF89a 2", "shrunk: the second save is made again")

    -- the time of a cache entry is that of its last use, not of another picture
    local large = assert(convert.to_png(svg))
    save(large, "GIF89a 3", 0.25)
    local copy = convert.shrink(large, 100)
    require("images.cache").touch(large)
    H.eq(read(copy), "GIF89a 3", "shrunk: the picture of an SVG")
    H.eq(convert.shrink(large, 100), copy, "... shown again, the same copy")

    local report = dir .. "/report.pdf"
    save(report, "%PDF 1", 0.25)
    local page = require("images.pdf").cache_file(report, 1, 120)
    H.eq(require("images.pdf").cache_file(report, 1, 120), page, "pdf: the same file, the same entry")
    save(report, "%PDF 2", 0.75)
    H.ok(require("images.pdf").cache_file(report, 1, 120) ~= page, "pdf: the second save has an entry of its own")

    -- ── the caches in memory ──────────────────────────────────────────────
    vim.system = real.system
    proc.has_magick = function()
      return false
    end
    local shot = dir .. "/shot.png"
    save(shot, png(100), 0.25)
    H.eq(require("images.pixels").read(shot).width, 100, "pixels: read")
    H.eq(require("images.info").collect(shot).width, 100, "info: read")
    save(shot, png(80), 0.75)
    H.eq(require("images.pixels").read(shot).width, 80, "pixels: the second save is read again")
    H.eq(require("images.info").collect(shot).width, 80, "info: the second save is read again")

    local sampled = 0
    blocks.available = function()
      return true
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    blocks.sample_async = function(_, cols, rows, on_done)
      sampled = sampled + 1
      on_done(("\100"):rep(blocks.frame_bytes(cols, rows)))
    end
    local display = { max_cols = 20, max_rows = 10 }
    save(shot, png(90), 0.125)
    ascii.open(shot, display)
    ascii.close()
    ascii.open(shot, display)
    ascii.close()
    H.eq(sampled, 1, "ascii: sampled once")
    save(shot, png(90), 0.625)
    ascii.open(shot, display)
    ascii.close()
    H.eq(sampled, 2, "ascii: the second save is sampled again")

    proc.has_magick = function()
      return true
    end
    terminal.capability = function()
      return { ok = true }
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    anchor.draw = function() end
    local cut = {} ---@type string[]
    ---@diagnostic disable-next-line: duplicate-set-field
    convert.crop = function(_, _, out, _, on_done)
      cut[#cut + 1] = out
      vim.fn.mkdir(vim.fs.dirname(out), "p")
      H.write(out, "crop")
      on_done(out)
    end
    local function zoom_once()
      H.ok(zen.open(shot), "zen opens")
      H.ok(zen.zoom(2), "zen zooms")
      zen.close()
    end
    save(shot, png(200), 0.375)
    zoom_once()
    zoom_once()
    H.eq(#cut, 1, "zen: the view is cut once")
    save(shot, png(200), 0.875)
    zoom_once()
    H.eq(#cut, 2, "zen: the second save is cut again")
  end)

  vim.system, proc.has_magick = real.system, real.has
  anchor.draw, convert.crop, terminal.capability = real.draw, real.crop, real.capability
  blocks.available, blocks.sample_async = real.available, real.sample
  if not ok then error(failure, 0) end
end
