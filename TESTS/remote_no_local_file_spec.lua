-- TESTS/remote_no_local_file_spec.lua — commands that need a file on disk, on a picture from the net.
--
-- They say so in one sentence without the secrets of the address, start no program and ask nobody.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images = require("images")
  local URL = "https://user:pw@h.example/dir/shot.png?token=s3cret"
  require("images.config").setup({ display = { assume_supported = true, remote = { enabled = true } } })

  local real = { system = vim.system, notify = vim.notify, fetch = require("images.remote").fetch }
  local started, said, fetched = {}, {}, 0
  vim.system = function(argv)
    started[#started + 1] = table.concat(argv, " ")
    error("no program may start")
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  require("images.remote").fetch = function()
    fetched = fetched + 1
  end

  local commands = {
    info = images.info,
    replace = images.replace,
    export = images.export,
    redact = images.redact,
    optimise = images.optimise,
    ocr = images.ocr,
    scale = function(path)
      return images.scale("50%", path)
    end,
    convert = function(path)
      return images.convert("jpg", path)
    end,
    draw = function(path)
      return images.draw(0, "full", path)
    end,
  }

  local passed, failure = pcall(function()
    H.scratch({ ("![x](%s)"):format(URL) }, "markdown")
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    for name, run in pairs(commands) do
      for _, given in ipairs({ "under the cursor", "as an argument" }) do
        said = {}
        local ok, result = pcall(run, given == "as an argument" and URL or nil)
        local what = ("%s, %s"):format(name, given)
        H.ok(ok, what .. ": no error (" .. tostring(result) .. ")")
        H.falsy(result, what .. ": not started")
        H.eq(#said, 1, what .. ": one message")
        H.contains(said[1] or "", "picture from the net", what .. ": says what is wrong")
        H.contains(said[1] or "", "https://h.example/dir/shot.png", what .. ": names the picture")
        H.falsy((said[1] or ""):find("s3cret", 1, true) or (said[1] or ""):find("pw", 1, true), what .. ": no secrets")
      end
    end
    H.eq(table.concat(started, "; "), "", "no program was started")
    H.eq(fetched, 0, "nothing was asked of the net")

    -- An address that is no picture, or that nobody can load, is not repeated with its secrets either.
    for _, line in ipairs({
      "[x](https://user:pw@h.example/api?token=s3cret)",
      "[x](ftp://user:pw@h.example/a.png?token=s3cret)",
    }) do
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { line })
      vim.api.nvim_win_set_cursor(0, { 1, 8 })
      said = {}
      images.hover()
      H.eq(#said, 1, "hover on " .. line .. ": one message")
      H.falsy(said[1]:find("s3cret", 1, true) or said[1]:find("pw", 1, true), "... without the secrets: " .. said[1])
    end
  end)
  vim.system, vim.notify, require("images.remote").fetch = real.system, real.notify, real.fetch
  require("images.config").setup(nil)
  if not passed then error(failure, 0) end
end
