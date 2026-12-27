-- TESTS/copy_overwrite_spec.lua -- `:Image scale`, `optimise` and `convert` replace a file that is there only after a
-- yes: No and "nobody there" leave its bytes as they are, `!` does not ask.
--
-- ImageMagick, the user interface and the question are stand-ins; no program is started.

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
    local source = dir .. "/p.png"
    H.write(source, PNG .. string.rep("x", 64))

    local function content(path)
      local f = assert(io.open(path, "rb"))
      local text = f:read("*a")
      f:close()
      return text
    end
    local function settle()
      vim.wait(50, function()
        return false
      end, 5)
    end

    for _, case in ipairs({
      {
        name = "scale",
        cmd = "scale 50%",
        out = dir .. "/p.scaled.png",
        lua = function()
          return images.scale("50%", source)
        end,
      },
      {
        name = "optimise",
        cmd = "optimise",
        out = dir .. "/p.optimised.png",
        lua = function()
          return images.optimise(source)
        end,
      },
      {
        name = "convert",
        cmd = "convert jpg",
        out = dir .. "/p.jpg",
        lua = function()
          return images.convert("jpg", source)
        end,
      },
    }) do
      local function reset(yes, has_ui)
        H.write(case.out, "old")
        started, asked, said, answer, ui = 0, {}, {}, yes, has_ui ~= false
      end
      local what = case.name

      reset(false)
      H.eq(case.lua(), false, what .. ", no: not started")
      settle()
      H.eq(#asked, 1, what .. ", no: asked once")
      H.contains(asked[1] or "", vim.fs.basename(case.out), what .. ": the question names the file")
      H.eq(started, 0, what .. ", no: nothing run")
      H.eq(content(case.out), "old", what .. ", no: the file is as it was")
      H.contains(table.concat(said, "|"), "not overwritten", what .. ", no: said")

      reset(true, false)
      case.lua()
      settle()
      H.eq(#asked, 0, what .. ", no UI: nobody is asked")
      H.eq(content(case.out), "old", what .. ", no UI: the file is as it was")

      reset(true)
      case.lua()
      settle()
      H.eq(#asked, 1, what .. ", yes: asked once")
      H.eq(content(case.out), "new", what .. ", yes: replaced")

      reset(false)
      vim.cmd(("Image! %s %s"):format(case.cmd, source))
      settle()
      H.eq(#asked, 0, what .. ", `!`: no question")
      H.eq(content(case.out), "new", what .. ", `!`: replaced")

      vim.uv.fs_unlink(case.out)
      started, asked = 0, {}
      case.lua()
      settle()
      H.eq(#asked, 0, what .. ", no file there: no question")
      H.eq(content(case.out), "new", what .. ", no file there: written")
    end
  end)

  proc.magick_bin, proc.async, set.confirm_overwrite = real.bin, real.async, real.confirm
  vim.api.nvim_list_uis, vim.notify = real.uis, real.notify
  require("images.config").setup(nil)
  pcall(vim.api.nvim_del_user_command, "Image")
  H.ok(ok, tostring(err))
end
