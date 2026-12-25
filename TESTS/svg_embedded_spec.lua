-- TESTS/svg_embedded_spec.lua — an ImageMagick that takes a picture inside an SVG for the name of a file.
--
-- ImageMagick is a stand-in that fails with the text of version 7.1.2-18 (Ubuntu 26.04). What the user reads names the
-- cause and what helps, on every way the text can take, and never holds the contents of the picture. Any other failure
-- of the same SVG keeps its own text.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local proc, convert, images = require("images.proc"), require("images.convert"), require("images")
  local terminal = require("images.terminal")
  local real = {
    system = vim.system,
    has_magick = proc.has_magick,
    available = terminal.available,
    notify = vim.notify,
    pdfport = package.loaded["pdfport"],
  }
  require("images.config").setup({
    display = { assume_supported = true, terminal_probe = false, hover_mode = "overlay" },
  })
  local PIXELS = vim.base64.encode(require("images.testcard").build(40, 30))
  local SVG = "<svg xmlns='http://www.w3.org/2000/svg' width='40' height='30'>"
    .. ("<image href='data:image/png;base64,%s' width='9' height='9'/></svg>"):format(PIXELS)
  local function unread(open, name, close)
    return ("magick: unable to open image %s%s;base64,%s%s: No such file or directory @ error/blob.c/OpenBlob/3710.\n"):format(
      open,
      name,
      PIXELS,
      close
    )
  end

  local stderr = ""
  proc.has_magick = function()
    return true
  end
  vim.system = function(_, _, on_exit)
    local result = { code = 1, signal = 0, stdout = "", stderr = stderr }
    if on_exit then vim.schedule(function()
      on_exit(result)
    end) end
    return {
      kill = function() end,
      wait = function()
        return result
      end,
    }
  end
  terminal.available = function()
    return true
  end
  local said = {}
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end

  ---@param start fun(answer: fun(text: string|nil))
  ---@return string
  local function answer_of(start)
    local text
    start(function(err)
      text = err or "no error"
    end)
    vim.wait(2000, function()
      return text ~= nil
    end, 5)
    return text or "no answer"
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    local path = dir .. "/inside.svg"
    H.write(path, SVG)
    local function with_pdfport()
      package.loaded["pdfport"] = {
        can_create = function()
          return true
        end,
        create = function(opts)
          opts.__callback({ status = "error", error = stderr })
        end,
      }
    end
    local ways = {
      ["to_png"] = function(done)
        done(select(2, convert.to_png(path)))
      end,
      ["to_png_async"] = function(done)
        convert.to_png_async(path, function(_, err)
          done(err)
        end)
      end,
      [":Image show"] = function(done)
        said = {}
        images.show(path)
        vim.wait(2000, function()
          return #said > 0
        end, 5)
        H.eq(#said, 1, ":Image show: one message")
        done(said[1])
      end,
      ["scale"] = function(done)
        convert.resize(path, "50%", function(_, err)
          done(err)
        end)
      end,
      ["export"] = function(done)
        package.loaded["pdfport"] = {} -- none that can make a PDF of images
        convert.to_pdf(path, function(_, err)
          done(err)
        end)
      end,
      ["export through pdfport.nvim"] = function(done)
        with_pdfport()
        convert.to_pdf(path, function(_, err)
          done(err)
        end)
      end,
      ["export of several through pdfport.nvim"] = function(done)
        with_pdfport()
        convert.to_pdf_multi({ path, path }, nil, function(_, err)
          done(err)
        end)
      end,
      ["block graphics"] = function(done)
        done(select(2, require("images.blocks").sample({ path }, 4, 2)))
      end,
    }
    for name, way in vim.spairs(ways) do
      stderr = unread("'", "image/png", "'")
      local text = answer_of(way)
      H.contains(text, "this ImageMagick cannot read the pictures an SVG carries inside", name .. ": the cause")
      H.contains(text, "7.1.2-26", name .. ": a version that can")
      H.contains(text, "librsvg2-bin", name .. ": ... or what helps this one")
      H.eq(text:find("base64", 1, true) or text:find(PIXELS:sub(1, 8), 1, true), nil, name .. ": not the picture itself")

      stderr = "magick: delegate failed `rsvg-convert' @ error/delegate.c/InvokeDelegate/1928.\n"
      text = answer_of(way)
      H.contains(text, vim.trim(stderr), name .. ": another failure of the same SVG keeps its text")
      H.eq(text:find("this ImageMagick", 1, true), nil, name .. ": ... and is not explained")
    end

    for label, text in pairs({
      ["the quotes of other versions"] = unread("`", "image/png", "'"),
      ["quotes of a typesetter"] = unread("\226\128\152", "image/svg+xml", "\226\128\153"),
      ["after another line"] = "magick: something else @ warning/a.c/B/1.\n" .. unread("'", "image/jpeg", "'"),
    }) do
      H.eq(proc.reason(text), proc.NO_EMBEDDED, label)
    end
    for _, text in ipairs({
      "magick: unable to open image '/tmp/image/png.svg': No such file or directory @ error/blob.c/OpenBlob/3710.",
      "magick: unable to open image 'image/png': No such file or directory @ error/blob.c/OpenBlob/3710.",
      "magick: improper image header `data.png' @ error/png.c/ReadPNGImage/4195.",
      "",
    }) do
      H.eq(proc.reason(text .. "\n"), text, "as it is: " .. text)
    end
    H.eq(proc.reason(nil), "", "nothing said")
    H.eq(
      proc.reason(("magick: no such picture `data:image/png;base64,%s' @ error/x.c/Y/1."):format(PIXELS)),
      "magick: no such picture `data:image/png;base64,...' @ error/x.c/Y/1.",
      "an unknown text with a picture in it: as it is, without the picture"
    )
  end)
  images.clear()
  vim.system, vim.notify = real.system, real.notify
  proc.has_magick, terminal.available = real.has_magick, real.available
  package.loaded["pdfport"] = real.pdfport
  require("images.config").setup(nil)
  if not passed then error(failure, 0) end
end
