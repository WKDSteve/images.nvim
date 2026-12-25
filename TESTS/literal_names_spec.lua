-- TESTS/literal_names_spec.lua — a file really named `$NAME.png` while the variable is set: an action writes to
-- the picture that is shown, never to the one the variable leads to. What the user types is expanded, once.
--
-- The clipboard and ImageMagick are doubles.

---@param H table harness from TESTS/harness.lua
return function(H)
  local images = require("images")
  local paste = require("images.paste")
  local proc = require("images.proc")
  local resolve = require("images.resolve")
  local notifier = require("lib.nvim.notify")
  require("images.config").setup(nil)

  local PNG = "\137PNG\r\n\26\nnew"
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/docs/$IMAGES_SPEC_NAME", "p")
  vim.fn.mkdir(dir .. "/docs/val", "p")
  dir = vim.fs.normalize(vim.uv.fs_realpath(dir) or dir, { expand_env = false })
  local docs = dir .. "/docs"

  ---@param path string
  ---@return string|nil
  local function read(path)
    local fd = io.open(path, "rb")
    if not fd then return nil end
    local bytes = fd:read("*a")
    fd:close()
    return bytes
  end

  local saved = {
    is_windows = package.loaded["lib.nvim.cross.platform.is_windows"],
    worker = package.loaded["images.win_clipboard_worker"],
    pdfport = package.loaded["pdfport"],
    has_magick = proc.has_magick,
    system = vim.system,
    create = notifier.create,
    cwd = vim.uv.cwd(),
  }
  local said = {}
  package.loaded["lib.nvim.cross.platform.is_windows"] = function()
    return true
  end
  package.loaded["images.win_clipboard_worker"] = {
    save_to_file = function(out, cb)
      H.write(out, PNG)
      cb(true)
    end,
  }
  package.loaded["pdfport"] = { can_create = false }
  ---@diagnostic disable: duplicate-set-field
  proc.has_magick = function()
    return true
  end
  vim.system = function(argv, _, on_exit)
    H.write(argv[#argv]:gsub("^%a+:(.:?/)", "%1"), PNG)
    local result = { code = 0, signal = 0, stdout = "", stderr = "" }
    if on_exit then vim.schedule(function()
      on_exit(result)
    end) end
    return {
      wait = function()
        return result
      end,
    }
  end
  notifier.create = function()
    return setmetatable({}, {
      __index = function(_, level)
        return function(message)
          said[#said + 1] = level .. " " .. message
        end
      end,
    })
  end
  ---@diagnostic enable: duplicate-set-field

  vim.env.IMAGES_SPEC_NAME = "val"
  vim.env.IMAGES_SPEC_TWICE = "$IMAGES_SPEC_NAME"

  local ok, err = pcall(function()
    vim.uv.chdir(docs) -- not nvim_set_current_dir, which expands a name itself
    local buf = H.scratch({ "![]($IMAGES_SPEC_NAME.png)", "![]($IMAGES_SPEC_NAME/a.png)", "![]($IMAGES_SPEC_NAME/b.png)" })
    vim.api.nvim_buf_set_name(buf, docs .. "/page.md")

    local LITERAL, OTHER = docs .. "/$IMAGES_SPEC_NAME", docs .. "/val"
    ---Both files anew, and nothing else beside them.
    local function reset()
      for name in vim.fs.dir(docs) do
        if name:find("%.%w+$") then vim.uv.fs_unlink(docs .. "/" .. name) end
      end
      H.write(LITERAL .. ".png", "GIF89a literal")
      H.write(OTHER .. ".png", "other")
      said = {}
    end
    ---@param label string
    ---@param run fun()
    ---@param written string  what the action writes, without the folder
    local function acts(label, run, written)
      reset()
      run()
      vim.wait(5000, function()
        return #said > 0
      end, 5)
      H.eq(#said, 1, label .. ": one message")
      H.contains(said[1], "info ", label .. ": done")
      H.eq(read(docs .. "/" .. written), PNG, label .. ": the picture that is shown")
      H.eq(read(OTHER .. ".png"), "other", label .. ": not the one the variable leads to")
      for name in vim.fs.dir(docs) do
        H.falsy(name:match("^val%.") and name ~= "val.png", label .. ": nor anything beside that: " .. name)
      end
    end

    -- ── a link in the document ──────────────────────────────────────────────
    reset()
    H.write(LITERAL .. "/a.png", "literal")
    H.write(OTHER .. "/a.png", "other")
    H.write(OTHER .. "/b.png", "other")
    local found = require("images.scan").buffer(buf)
    H.eq(found[1].path, LITERAL .. ".png", "the file of the literal name is shown")
    H.eq(found[2].path, LITERAL .. "/a.png", "also in a folder named so")
    H.eq(found[3].path, OTHER .. "/b.png", "else the variable leads to it")
    vim.env.IMAGES_SPEC_DIR = OTHER
    H.eq(resolve.to_path("$IMAGES_SPEC_DIR/b.png", buf), OTHER .. "/b.png", "also as an absolute path")
    vim.env.IMAGES_SPEC_DIR = nil

    vim.api.nvim_win_set_cursor(0, { 1, 5 })
    local NAME = "$IMAGES_SPEC_NAME"
    acts("replace", function()
      paste.replace()
    end, NAME .. ".png")
    acts("convert", function()
      images.convert("webp")
    end, NAME .. ".webp")
    acts("scale", function()
      images.scale("50%")
    end, NAME .. ".scaled.png")
    acts("export", function()
      images.export()
    end, NAME .. ".pdf")

    -- ── the path of a file, as a tree, a picker or images.nvim itself hands it on ──
    acts("replace a path", function()
      paste.replace(LITERAL .. ".png")
    end, NAME .. ".png")
    acts("convert a path", function()
      images.convert("webp", LITERAL .. ".png")
    end, NAME .. ".webp")
    local zen, opened = require("images.zen"), nil
    local open = zen.open
    ---@diagnostic disable-next-line: duplicate-set-field
    zen.open = function(path)
      opened = path
      return false
    end
    local info = require("images.info")
    local collect = info.collect
    ---@diagnostic disable-next-line: duplicate-set-field
    info.collect = function()
      return { width = 10, height = 10 }
    end
    require("images.redact").open()
    zen.open, info.collect = open, collect
    H.eq(opened, LITERAL .. ".png", "redact opens the picture that is shown")
    H.eq(resolve.path_or_cursor(opened), LITERAL .. ".png", "and so does the window that draws it")
    H.eq(require("images.browse").roots("cwd"), docs)
    vim.uv.chdir(LITERAL)
    H.eq(require("images.browse").roots("cwd"), LITERAL, "the working directory is a real folder")
    vim.uv.chdir(docs)

    -- ── typed by the user: expanded, exactly once ───────────────────────────
    reset()
    H.eq(resolve.typed_path("$IMAGES_SPEC_NAME.png"), LITERAL .. ".png", "a typed name that is there is taken as it is")
    H.eq(resolve.typed_path("./$IMAGES_SPEC_NAME/a.png"), LITERAL .. "/a.png", "...also in a folder named so")
    H.eq(resolve.typed_path("$IMAGES_SPEC_NAME/a.png"), OTHER .. "/a.png", "a variable alone in front is expanded")
    H.eq(resolve.typed_path("$IMAGES_SPEC_TWICE.png"), LITERAL .. ".png", "what a variable holds is not expanded again")
    vim.uv.fs_unlink(LITERAL .. ".png")
    H.eq(resolve.typed_path("$IMAGES_SPEC_NAME.png"), OTHER .. ".png", "without that file the variable is expanded")
    H.write(LITERAL .. ".png", "GIF89a literal")
    require("images.bindings.usrcmds").register(require("images.config").setup({ command = "ImageLiteral" }))
    local replaced = {}
    local real = images.replace
    ---@diagnostic disable-next-line: duplicate-set-field
    images.replace = function(path)
      replaced[#replaced + 1] = resolve.path_or_cursor(path)
    end
    vim.cmd("ImageLiteral replace $IMAGES_SPEC_TWICE.png")
    -- which of the two is meant while both files are there is up to the composer of lib.nvim
    vim.uv.fs_unlink(LITERAL .. ".png")
    vim.cmd("ImageLiteral replace $IMAGES_SPEC_NAME.png")
    images.replace = real
    H.eq(replaced[1], LITERAL .. ".png", "...by the command as well, once")
    H.eq(replaced[2], OTHER .. ".png", "...and where no file has the name of the variable")
  end)

  vim.env.IMAGES_SPEC_NAME, vim.env.IMAGES_SPEC_TWICE, vim.env.IMAGES_SPEC_DIR = nil, nil, nil
  vim.uv.chdir(saved.cwd)
  package.loaded["lib.nvim.cross.platform.is_windows"] = saved.is_windows
  package.loaded["images.win_clipboard_worker"] = saved.worker
  package.loaded["pdfport"] = saved.pdfport
  proc.has_magick, vim.system, notifier.create = saved.has_magick, saved.system, saved.create
  pcall(vim.api.nvim_del_user_command, "ImageLiteral")
  require("images.config").setup(nil)
  vim.fn.delete(dir, "rf")
  if not ok then error(err, 0) end
end
