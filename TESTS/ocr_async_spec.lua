-- TESTS/ocr_async_spec.lua — `images.ocr.run` waits for no process: neither for the PNG of an SVG nor for the list
-- of languages in its error message.
--
-- `vim.system` is a stand-in: `wait()` throws, so a blocking path fails loudly. Neither tesseract nor ImageMagick is
-- needed.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local ocr, config = require("images.ocr"), require("images.config")
  local executable = require("lib.nvim.cross.executable")
  local real = { system = vim.system, exists = executable.exists }
  local calls = {}
  vim.system = function(argv, _, on_exit)
    calls[#calls + 1] = { argv = argv, on_exit = on_exit }
    return {
      wait = function()
        error("images.ocr.run must not wait for " .. tostring(argv[1]))
      end,
      kill = function() end,
    }
  end
  executable.exists = function(name)
    return name == "magick" or real.exists(name)
  end
  config.setup({ ocr = { bin = "/fake/tesseract" }, process = { magick_memory = false, magick_time_s = false } })
  ocr.clear()

  ---@param done fun(): boolean
  ---@param what string
  local function await(done, what)
    H.ok(vim.wait(5000, done, 10), what)
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    local svg = dir .. "/drawing.svg"
    H.write(svg, '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="5" height="5"/></svg>')

    local fired, text, err = false, nil, nil
    ocr.run(svg, { lang = "zzz" }, function(t, e)
      fired, text, err = true, t, e
    end)
    H.falsy(fired, "the call returns before the conversion has answered")

    await(function()
      return #calls == 1
    end, "magick converts the SVG")
    H.contains(calls[1].argv[1], "magick", "the conversion")
    H.write(calls[1].argv[#calls[1].argv], "png")
    calls[1].on_exit({ code = 0, signal = 0, stdout = "", stderr = "" })

    await(function()
      return #calls == 2
    end, "tesseract reads the PNG")
    H.contains(calls[2].argv[2], ".png", "not the SVG")
    calls[2].on_exit({ code = 1, signal = 0, stdout = "", stderr = "Failed loading language 'zzz'" })

    await(function()
      return #calls == 3
    end, "the installed languages are asked for")
    H.eq(calls[3].argv[2], "--list-langs", "the list")
    H.falsy(fired, "... before the error is told")
    calls[3].on_exit({ code = 0, signal = 0, stdout = "List of available languages (2):\neng\ndeu\n", stderr = "" })

    await(function()
      return fired
    end, "the run ends")
    H.falsy(text, "no text")
    H.contains(err or "", "available: deu, eng", "what is installed instead")
  end)

  vim.system, executable.exists = real.system, real.exists
  config.setup(nil)
  ocr.clear()
  if not passed then error(failure, 0) end
end
