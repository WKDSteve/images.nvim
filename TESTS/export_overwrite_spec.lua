-- TESTS/export_overwrite_spec.lua -- `:Image export` of one image replaces a PDF that is there only after a yes:
-- No and "nobody there" leave its bytes as they are; `!` and `--yes` do not ask.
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
  }
  local PNG = "\137PNG\r\n\26\n"
  local started, asked, said, answer, ui = 0, {}, {}, false, true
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
    local source, out = dir .. "/p.png", dir .. "/p.pdf"
    H.write(source, PNG .. string.rep("x", 64))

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

    -- pdfport.nvim writes the same name by itself; both routes must ask first
    local routes = {
      magick = {},
      pdfport = {
        can_create = function()
          return true
        end,
        create = function(opts)
          started = started + 1
          H.write(out, "new")
          opts.__callback({ status = "ok", path = out })
        end,
      },
    }
    for route, stand_in in vim.spairs(routes) do
      package.loaded["pdfport"] = stand_in

      reset(false)
      H.eq(images.export(source), false, route .. ", no: not started")
      settle()
      H.eq(#asked, 1, route .. ", no: asked once")
      H.contains(asked[1] or "", "p.pdf", route .. ": the question names the file")
      H.eq(started, 0, route .. ", no: nothing run")
      H.eq(content(), "old", route .. ", no: the file is as it was")
      H.contains(table.concat(said, "|"), "not overwritten", route .. ", no: said")

      reset(false)
      vim.cmd("Image export " .. source)
      settle()
      H.eq(#asked, 1, route .. ", command, no: asked once")
      H.eq(content(), "old", route .. ", command, no: the file is as it was")

      reset(true, false)
      images.export(source)
      settle()
      H.eq(#asked, 0, route .. ", no UI: nobody is asked")
      H.eq(content(), "old", route .. ", no UI: the file is as it was")

      reset(true)
      images.export(source)
      settle()
      H.eq(#asked, 1, route .. ", yes: asked once")
      H.eq(content(), "new", route .. ", yes: replaced")

      for _, cmd in ipairs({ "Image! export " .. source, "Image export " .. source .. " --yes" }) do
        reset(false)
        local ran, why = pcall(vim.cmd, cmd)
        H.ok(ran, route .. ": the command runs: " .. tostring(why))
        settle()
        H.eq(#asked, 0, route .. ", " .. cmd:gsub(vim.pesc(dir), "<dir>") .. ": no question")
        H.eq(content(), "new", route .. ": replaced")
      end

      vim.uv.fs_unlink(out)
      started, asked = 0, {}
      images.export(source)
      settle()
      H.eq(#asked, 0, route .. ", no file there: no question")
      H.eq(content(), "new", route .. ", no file there: written")
    end
  end)

  package.loaded["pdfport"] = real.pdfport
  proc.magick_bin, proc.async, set.confirm_overwrite = real.bin, real.async, real.confirm
  vim.api.nvim_list_uis, vim.notify = real.uis, real.notify
  require("images.config").setup(nil)
  pcall(vim.api.nvim_del_user_command, "Image")
  H.ok(ok, tostring(err))
end
