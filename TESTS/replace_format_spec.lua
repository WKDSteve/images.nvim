-- TESTS/replace_format_spec.lua — `:Image replace` on a file that is no PNG: converted, or refused with the old
-- file untouched. The clipboard and ImageMagick are doubles.

---@param H table harness from TESTS/harness.lua
return function(H)
  local paste = require("images.paste")
  local proc = require("images.proc")
  local notifier = require("lib.nvim.notify")
  require("images.config").setup(nil)

  local PNG, JPG = "\137PNG\r\n\26\nfrom the clipboard", "\255\216\255converted"
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")

  local function read(path)
    local fd = assert(io.open(path, "rb"))
    local bytes = fd:read("*a")
    fd:close()
    return bytes
  end

  local saved = {
    is_windows = package.loaded["lib.nvim.cross.platform.is_windows"],
    worker = package.loaded["images.win_clipboard_worker"],
    has_magick = proc.has_magick,
    async = proc.async,
    create = notifier.create,
  }
  local asked, runs, said, temps = 0, {}, {}, {}
  local magick, result, output = true, { code = 0, stderr = "" }, JPG

  package.loaded["lib.nvim.cross.platform.is_windows"] = function()
    return true
  end
  package.loaded["images.win_clipboard_worker"] = {
    save_to_file = function(out, cb)
      asked = asked + 1
      temps[#temps + 1] = out
      H.write(out, PNG)
      cb(true)
    end,
  }
  ---@diagnostic disable: duplicate-set-field
  proc.has_magick = function()
    return magick
  end
  proc.async = function(argv, _, on_exit)
    runs[#runs + 1] = argv
    temps[#temps + 1] = argv[#argv]
    if output then H.write(argv[#argv], output) end
    on_exit(result)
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

  ---@param name string
  ---@return string bytes what the file holds afterwards
  ---@return string message
  local function replace(name)
    local file = dir .. "/" .. name
    H.write(file, "old bytes")
    asked, runs, said, temps = 0, {}, {}, {}
    paste.replace(file)
    vim.wait(5000, function()
      return #said > 0
    end, 5)
    H.eq(#said, 1, name .. ": one message")
    for _, temp in ipairs(temps) do
      H.eq(vim.uv.fs_stat(temp), nil, name .. ": no temporary file is left")
    end
    H.eq(#vim.fn.readdir(dir), 1, name .. ": nor anything beside the file")
    local bytes = read(file)
    vim.uv.fs_unlink(file)
    return bytes, said[1] or ""
  end

  local ran, err = pcall(function()
    -- converted, whatever the case of the extension
    for _, name in ipairs({ "photo.jpg", "photo.JPEG", "photo.webp" }) do
      local bytes, message = replace(name)
      H.eq(bytes, JPG, name .. " holds the converted image")
      H.contains(message, "info replaced: ")
      H.eq(#runs, 1)
      local out = runs[1][#runs[1]]
      H.eq(vim.fn.fnamemodify(out, ":e"), vim.fn.fnamemodify(name, ":e"):lower(), "the format is asked for")
      H.falsy(vim.startswith(vim.fs.normalize(out), vim.fs.normalize(dir)), "never written into the old file")
      H.eq(vim.tbl_contains(runs[1], "-alpha"), name ~= "photo.webp", name .. ": white behind transparency where needed")
    end
    H.eq((replace("shot.png")), PNG, "a PNG is taken as it is")
    H.eq(#runs, 0, "without ImageMagick")

    -- refused before the clipboard is read
    ---@param name string
    ---@param expected string
    local function refused(name, expected)
      local left, message = replace(name)
      H.eq(left, "old bytes", name .. " stays as it was")
      H.contains(message, "error not replaced: ")
      H.contains(message, expected)
      H.eq(asked, 0, name .. ": the clipboard is not read")
    end
    refused("drawing.svg", "SVG")
    refused("drawing.SVG", "SVG")
    refused("notes.md", "not an image file")
    magick = false
    refused("photo.jpg", "needs ImageMagick")
    H.eq((replace("shot.png")), PNG, "a PNG needs none")
    magick = true

    -- a conversion that fails, writes nothing, or writes a PNG again
    ---@param label string
    ---@param expected string
    local function failed(label, expected)
      local left, message = replace("photo.jpg")
      H.eq(left, "old bytes", label .. ": the old file stays")
      H.contains(message, "error could not replace the file", label)
      H.contains(message, expected, label)
    end
    result = { code = 1, stderr = "no encode delegate" }
    failed("an error", "no encode delegate")
    result, output = { code = 0, stderr = "" }, nil
    failed("no file", "produced no file")
    output = PNG
    failed("PNG bytes", "cannot write .jpg")
    output = ""
    failed("an empty file", "cannot write .jpg")

    -- the finished file cannot be put in place
    output = JPG
    local file_replace = require("images.file_replace")
    local move = file_replace.move
    ---@diagnostic disable-next-line: duplicate-set-field
    file_replace.move = function(src, dst)
      if vim.fs.basename(dst) == "photo.jpg" then return false, "no space left" end
      return move(src, dst)
    end
    local ok, move_err = pcall(failed, "a full disk", "no space left")
    file_replace.move = move
    H.ok(ok, tostring(move_err))

    -- a link: the format is that of the file behind it
    H.write(dir .. "/real.png", "old bytes")
    if vim.uv.fs_symlink(dir .. "/real.png", dir .. "/link.jpg") then -- Windows: with a privilege
      said, runs = {}, {}
      paste.replace(dir .. "/link.jpg")
      H.eq(read(dir .. "/real.png"), PNG, "the PNG behind a .jpg link gets a PNG")
      H.eq(#runs, 0)
    end
  end)

  package.loaded["lib.nvim.cross.platform.is_windows"] = saved.is_windows
  package.loaded["images.win_clipboard_worker"] = saved.worker
  proc.has_magick, proc.async, notifier.create = saved.has_magick, saved.async, saved.create
  vim.fn.delete(dir, "rf")
  H.ok(ran, tostring(err))
end
