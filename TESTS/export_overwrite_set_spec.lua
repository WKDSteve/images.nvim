-- TESTS/export_overwrite_set_spec.lua -- the export of a range or a folder replaces `<first stem>-<N>pages.pdf` only
-- after the same yes as the export of one image; `!` and `--yes` do not ask.
--
-- ImageMagick, pdfport.nvim, the user interface and the question are stand-ins; no program is started.

---@param H table harness from TESTS/harness.lua
return function(H)
  local proc = require("images.proc")
  local set = require("images.export_set")
  local images = require("images")
  local real = {
    bin = proc.magick_bin,
    async = proc.async,
    confirm = set.confirm_overwrite,
    uis = vim.api.nvim_list_uis,
    notify = vim.notify,
    pdfport = package.loaded["pdfport"],
    buf = vim.api.nvim_get_current_buf(),
  }
  local PNG = "\137PNG\r\n\26\n"
  local started, asked, said, answer, ui = 0, {}, {}, false, true
  local out
  proc.magick_bin = function()
    return "magick"
  end
  proc.async = function(argv, _, on_exit)
    started = started + 1
    H.write(argv[#argv], "new")
    on_exit({ code = 0, signal = 0, stdout = "", stderr = "" })
  end
  set.confirm_overwrite = function(path)
    asked[#asked + 1] = path
    return answer
  end
  vim.api.nvim_list_uis = function()
    return ui and { {} } or {}
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  require("images.bindings.usrcmds").register(require("images.config").setup({ command = "Image" }))

  local ok, err = pcall(H.tmpdir, function(dir)
    local folder = dir .. "/shots"
    H.write(folder .. "/a.png", PNG .. string.rep("x", 64))
    H.write(folder .. "/b.png", PNG .. string.rep("y", 64))
    out = folder .. "/a-2pages.pdf"
    H.scratch({ "![a](" .. folder .. "/a.png)", "![b](" .. folder .. "/b.png)" }, "markdown")

    local function content()
      local f = assert(io.open(out, "rb"))
      local text = f:read("*a")
      f:close()
      return text
    end
    local function settle()
      vim.wait(100, function()
        return false
      end, 5)
    end
    local function reset(yes, has_ui)
      H.write(out, "old")
      started, asked, said, answer, ui = 0, {}, {}, yes, has_ui ~= false
    end

    local routes = {
      magick = {},
      pdfport = {
        can_create = function()
          return true
        end,
        create = function(opts)
          started = started + 1
          H.write(opts.output, "new")
          opts.__callback({ status = "ok", path = opts.output })
        end,
      },
    }
    local exports = {
      range = {
        lua = function()
          return images.export_range(1, 2)
        end,
        cmd = "1,2Image",
        args = "",
      },
      folder = {
        lua = function()
          return images.export(folder)
        end,
        cmd = "Image",
        args = " " .. folder,
      },
    }
    for route, stand_in in vim.spairs(routes) do
      package.loaded["pdfport"] = stand_in
      for kind, export in vim.spairs(exports) do
        local at = route .. ", " .. kind

        reset(false)
        H.eq(export.lua(), false, at .. ", no: not started")
        settle()
        H.eq(#asked, 1, at .. ", no: asked once")
        H.contains(asked[1] or "", "a-2pages.pdf", at .. ": the question names the file")
        H.eq(started, 0, at .. ", no: nothing run")
        H.eq(content(), "old", at .. ", no: the file is as it was")
        H.contains(table.concat(said, "|"), "not overwritten", at .. ", no: said")

        reset(true, false)
        export.lua()
        settle()
        H.eq(#asked, 0, at .. ", no UI: nobody is asked")
        H.eq(content(), "old", at .. ", no UI: the file is as it was")

        reset(true)
        export.lua()
        settle()
        H.eq(#asked, 1, at .. ", yes: asked once")
        H.eq(content(), "new", at .. ", yes: replaced")

        for _, form in ipairs({ { "! export", "" }, { " export", " --yes" } }) do
          reset(false)
          vim.cmd(export.cmd .. form[1] .. export.args .. form[2])
          settle()
          H.eq(#asked, 0, at .. "," .. form[1] .. form[2] .. ": no question")
          H.eq(content(), "new", at .. "," .. form[1] .. form[2] .. ": replaced")
        end

        vim.uv.fs_unlink(out)
        started, asked = 0, {}
        export.lua()
        settle()
        H.eq(#asked, 0, at .. ", no file there: no question")
        H.eq(content(), "new", at .. ", no file there: written")
        vim.uv.fs_unlink(out)
      end
    end
  end)

  vim.api.nvim_set_current_buf(real.buf)
  package.loaded["pdfport"] = real.pdfport
  proc.magick_bin, proc.async, set.confirm_overwrite = real.bin, real.async, real.confirm
  vim.api.nvim_list_uis, vim.notify = real.uis, real.notify
  require("images.config").setup(nil)
  pcall(vim.api.nvim_del_user_command, "Image")
  H.ok(ok, tostring(err))
end
