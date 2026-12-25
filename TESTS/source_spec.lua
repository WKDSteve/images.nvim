-- TESTS/source_spec.lua — what ImageMagick is given to read when a picture is only shown.
--
-- It goes by the content of a file: a drawing called `a.png` is a drawing to it. So the format is read here first and
-- handed on, and a file that is no known picture starts nothing. The first half records the arguments and starts no
-- process, the second one asks the real ImageMagick.

---@param H table harness from TESTS/harness.lua
return function(H)
  local source, proc = require("images.source"), require("images.proc")
  require("images.config").setup(nil)

  -- ── formats by their first bytes ──────────────────────────────────────────
  local iso = function(brand, others)
    others = others or ""
    return "\0\0\0" .. string.char(16 + #others) .. "ftyp" .. brand .. "\0\0\0\0" .. others
  end
  local tga = "\0\0\2\0\0\0\0\0\0\0\0\0\40\0\30\0\24\0"
  local known = {
    { "\137PNG\r\n\26\n\0\0\0\13IHDR", "png" },
    { "\255\216\255\224\0\16JFIF", "jpeg" },
    { "GIF87a", "gif" },
    { "GIF89a", "gif" },
    { "RIFF\1\2\3\4WEBPVP8 ", "webp" },
    { "BM\0\0", "bmp" },
    { "II*\0\8\0\0\0", "tiff" },
    { "MM\0*\0\0\0\8", "tiff" },
    { "II+\0\8\0\0\0", "tiff" },
    { "II*\0\16\0\0\0CR", "cr2", "cr2" },
    { "MM\0*\0\0\0\8", "nef", "nef" },
    { "\0\0\1\0\1\0", "ico" },
    { "\0\0\2\0\1\0", "cur" },
    { iso("avif"), "avif" },
    { iso("avis"), "avif" },
    { iso("heic"), "heic" },
    { iso("mif1", "miafheic"), "heic" },
    { iso("mif1", "miafavif"), "avif" },
    { iso("crx "), "cr3" },
    { "\255\10\0", "jxl" },
    { "\0\0\0\12JXL \r\n\135\n", "jxl" },
    { "\0\0\0\12jP  \r\n\135\n", "jp2" },
    { "8BPS\0\1", "psd" },
    { "qoif", "qoi" },
    { "DDS ", "dds" },
    { "v/1\1", "exr" },
    { "#?RADIANCE\n", "hdr" },
    { "gimp xcf file", "xcf" },
    { "P6\n40 30\n", "ppm" },
    { "id=ImageMagick  version=1.0", "miff" },
    { tga, "tga", "tga" },
    { "\10\5\1\8" .. ("\0"):rep(20), "pcx", "pcx" },
    { "#define a_width 40\n", "xbm", "xbm" },
    { ("\0"):rep(522) .. "\0\17\2\255", "pict", "pct" },
  }
  for _, case in ipairs(known) do
    H.eq(source.format_of(case[1], case[3]), case[2], ("first bytes of %s (%s)"):format(case[2], vim.inspect(case[1]:sub(1, 12))))
  end
  local unknown = {
    { "<svg xmlns='http://www.w3.org/2000/svg'/>", "png" },
    { "<?xml version='1.0'?><svg/>", "jpg" },
    { "\239\187\191<svg/>", "webp" },
    { "\31\139\8\0", "png" },
    { "push graphic-context\nviewbox 0 0 9 9\n", "png" },
    { "<?xml version='1.0'?><image/>", "gif" },
    { "%!PS-Adobe-3.0 EPSF-3.0\n", "png" },
    { "%PDF-1.7\n", "png" },
    { "id=MagickCache", "png" },
    { "id=MagickPixelCache", "png" },
    { iso("isom"), "png" },
    { "", "png" },
    { "plain text, nothing else", "tga" },
  }
  for _, case in ipairs(unknown) do
    H.eq(source.format_of(case[1], case[2]), nil, "no picture: " .. vim.inspect(case[1]:sub(1, 20)))
  end

  -- ── every place that shows a picture ──────────────────────────────────────
  local PNG = "\137PNG\r\n\26\n" -- no size in it: whoever needs one has to ask
  local SVG = "<svg xmlns='http://www.w3.org/2000/svg' width='4' height='3'/>"

  ---@param dir string
  local function argv_of(dir)
    local real = { sync = proc.sync, async = proc.async, bin = proc.magick_bin }
    local started = {}
    local function answer(argv)
      started[#started + 1] = argv
      return { code = 1, signal = 0, stdout = "", stderr = "stand-in" }
    end
    proc.magick_bin = function()
      return "magick"
    end
    proc.sync = function(argv)
      return answer(argv), false
    end
    proc.async = function(argv, _, on_exit)
      on_exit(answer(argv))
    end
    local info, blocks, convert = require("images.info"), require("images.blocks"), require("images.convert")

    -- each starts one process for the picture at `path`, and says why if it does not
    local places = {
      identify = function(path)
        return (info.collect(path) or {}).unasked
      end,
      identify_async = function(path)
        local got
        info.collect_async(path, function(i)
          got = i
        end)
        vim.wait(2000, function()
          return got ~= nil
        end, 5)
        return got.unasked
      end,
      blocks = function(path)
        return select(2, blocks.sample({ path }, 4, 2))
      end,
      blocks_async = function(path)
        local why
        blocks.sample_async({ path }, 4, 2, function(_, err)
          why = err
        end)
        vim.wait(2000, function()
          return why ~= nil
        end, 5)
        return why
      end,
      to_png = function(path)
        return select(2, convert.to_png(path))
      end,
      shrink = function(path)
        return select(2, convert.shrink(path, 100))
      end,
      crop = function(path)
        local why
        convert.crop(path, "2x2+0+0", dir .. "/out.png", { first_frame = true }, function(_, err)
          why = err
        end)
        vim.wait(2000, function()
          return why ~= nil
        end, 5)
        return why
      end,
    }

    local cases = {
      { "a.png", PNG, "png:" },
      { "really-a-png.jpg", PNG, "png:" },
      { "b.jpg", "\255\216\255\224", "jpeg:" },
      { "c.gif", "GIF89a", "gif:" },
      { "d.webp", "RIFF\1\2\3\4WEBPxxxx", "webp:" },
      { "e.svg", SVG, "svg:" },
      { "drawing.png", SVG },
      { "drawing.jpg", "<?xml version='1.0'?>" .. SVG },
      { "text.png", "push graphic-context\n" },
      { "empty.png", "" },
    }
    local problems = {}
    for name, place in vim.spairs(places) do
      for _, case in ipairs(cases) do
        -- a file of its own per place: sizes are remembered
        local path = ("%s/%s-%s"):format(dir, name, case[1])
        H.write(path, case[2])
        started = {}
        local why = place(path)
        local input = started[1]
          and vim.iter(started[1]):find(function(word)
            return word:find(path, 1, true) ~= nil
          end)
        local want = case[3] and case[3] .. path or nil
        local got = input and (input:gsub("%[0%]$", "")) or nil
        if got ~= want then problems[#problems + 1] = ("%s %s: %s"):format(name, case[1], tostring(input)) end
        if not want and (#started > 0 or why ~= source.UNKNOWN) then
          problems[#problems + 1] = ("%s %s: started %d, said %s"):format(name, case[1], #started, tostring(why))
        end
      end
    end
    proc.sync, proc.async, proc.magick_bin = real.sync, real.async, real.bin
    return problems
  end
  H.eq(vim.inspect(H.tmpdir(argv_of)), "{}", "every place names the format, and leaves alone what is none")

  -- left alone on purpose: a note, no error
  local said = {}
  local notify = {
    info = function(msg)
      said[#said + 1] = "info " .. msg
    end,
    error = function(msg)
      said[#said + 1] = "error " .. msg
    end,
  }
  source.report(notify, source.UNKNOWN)
  source.report(notify, "conversion failed")
  H.ok(said[1]:find("^info not shown: ") ~= nil, "a file left alone is a note")
  H.eq(said[2], "error conversion failed", "a failure stays an error")

  -- ── the real ImageMagick ──────────────────────────────────────────────────
  if not proc.has_magick() then
    print("n/a  whether the pictures still come needs ImageMagick (magick)")
    return
  end
  H.tmpdir(function(dir)
    local info, blocks = require("images.info"), require("images.blocks")
    local function made(name)
      local out = dir .. "/" .. name
      local res = proc.sync({ "magick", "-size", "40x30", "gradient:red-blue", out }, { text = true })
      return res.code == 0 and vim.uv.fs_stat(out) and out or nil
    end
    local shown, absent = 0, {}
    for _, ext in ipairs({ "png", "jpg", "gif", "webp", "bmp", "tif", "ico", "avif", "tga", "psd", "ppm", "jp2", "pcx" }) do
      local path = made("a." .. ext)
      if path then
        local got = assert(info.collect(path))
        H.eq(("%sx%s"):format(tostring(got.width), tostring(got.height)), "40x30", "size of a ." .. ext)
        local raw, err = blocks.sample({ path }, 4, 2)
        H.ok(raw ~= nil, ("block graphics of a .%s: %s"):format(ext, tostring(err)))
        shown = shown + 1
      else
        absent[#absent + 1] = ext
      end
    end
    if #absent > 0 then print("n/a  this ImageMagick writes no " .. table.concat(absent, ", ")) end
    H.ok(shown >= 3, "at least PNG, GIF and BMP were tried")

    -- An SVG by name is still converted; the same drawing under the name of a photo is not looked into.
    H.write(dir .. "/a.svg", "<svg xmlns='http://www.w3.org/2000/svg' width='40' height='30'><rect width='9' height='9'/></svg>")
    H.eq(assert(info.collect(dir .. "/a.svg")).width, 40, "size of an SVG")
    vim.uv.fs_copyfile(dir .. "/a.svg", dir .. "/drawing.png")
    H.eq(assert(info.collect(dir .. "/drawing.png")).format, nil, "a drawing called .png is not read")
    -- and ImageMagick itself holds to the prefix
    local res = proc.sync({ "magick", "identify", "png:" .. dir .. "/drawing.png" }, { text = true })
    H.ok(res.code ~= 0, "ImageMagick refuses a drawing that is announced as a PNG")
  end)
end
