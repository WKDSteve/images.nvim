-- TESTS/convert_orientation_spec.lua — a phone photo stays upright when its metadata goes.
--
-- A camera stores the picture as the sensor saw it and notes in the EXIF orientation how to turn it.
-- Needs the real ImageMagick: whether pixels are turned is nothing a stub can answer.

---@param H table harness from TESTS/harness.lua
return function(H)
  local convert, proc = require("images.convert"), require("images.proc")
  require("images.config").setup(nil)
  if not proc.has_magick() then
    print("n/a  whether a photo is turned needs ImageMagick (magick)")
    return
  end

  ---@param path string
  ---@return string "<width>x<height>"
  local function size(path)
    local px = require("images.pixels").read(path)
    return px and ("%dx%d"):format(px.width, px.height) or "unreadable"
  end

  ---@param start fun(cb: fun(a: any, b: any))
  ---@return any a
  ---@return any b
  local function wait_for(start)
    local fired, a, b
    start(function(x, y)
      fired, a, b = true, x, y
    end)
    vim.wait(20000, function()
      return fired
    end, 10)
    return a, b
  end

  H.tmpdir(function(dir)
    local photo = dir .. "/photo.jpg"
    local made = proc.sync({ "magick", "-size", "400x300", "plasma:fractal", "-quality", "100", photo }, { text = true })
    H.eq(made.code, 0, "the photo is made: " .. tostring(made.stderr))

    -- EXIF with a single entry: orientation 6, "turn a quarter clockwise"
    local fd = assert(io.open(photo, "rb"))
    local jpeg = fd:read("*a")
    fd:close()
    local tiff = "II*\0\8\0\0\0" .. "\1\0" .. "\18\1\3\0\1\0\0\0\6\0\0\0" .. "\0\0\0\0"
    local exif = "Exif\0\0" .. tiff
    fd = assert(io.open(photo, "wb"))
    fd:write(jpeg:sub(1, 2), "\255\225\0", string.char(#exif + 2), exif, jpeg:sub(3))
    fd:close()
    H.eq(size(photo), "400x300", "stored lying on its side")

    local out, err = wait_for(function(cb)
      convert.optimise(photo, { quality = 50 }, cb)
    end)
    H.ok(out, "optimise writes a copy: " .. tostring(err))
    H.eq(size(out), "300x400", "optimise: upright")

    out, err = wait_for(function(cb)
      convert.to_format(photo, "png", cb)
    end)
    H.ok(out, "convert writes a copy: " .. tostring(err))
    H.eq(size(out), "300x400", "convert: upright")

    local box = { { x1 = 0, y1 = 0, x2 = 9, y2 = 9 } }
    out, err = wait_for(function(cb)
      convert.redact(photo, box, cb)
    end)
    H.ok(out, "redact writes a copy: " .. tostring(err))
    H.eq(size(out), "300x400", "redact: upright")
    out, err = wait_for(function(cb)
      convert.redact(photo, box, cb, dir .. "/preview.jpg")
    end)
    H.ok(out, "redact writes a preview: " .. tostring(err))
    H.eq(size(out), "400x300", "the preview keeps the pixels the boxes are counted in")
  end)
end
