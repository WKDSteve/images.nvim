-- Test doubles: the cases below replace a module function for the length of one case and put the original back.
---@diagnostic disable: duplicate-set-field
-- TESTS/buffer_view_spec.lua — `display.show_on_open`: an opened raster image file shows the picture, the bytes
-- stay untouched. Drawing is checked through a double of images.terminal.draw (no graphics terminal headless).

---@param H table harness from TESTS/harness.lua
return function(H)
  local config = require("images.config")
  local view = require("images.buffer_view")
  local terminal = require("images.terminal")

  -- A 1x1 RGBA PNG.
  local PNG =
    vim.base64.decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

  local function write(path, bytes)
    local f = assert(io.open(path, "wb"))
    f:write(bytes)
    f:close()
  end

  local function read(path)
    local f = assert(io.open(path, "rb"))
    local bytes = f:read("*a")
    f:close()
    return bytes
  end

  local function setup(on)
    local cfg = config.setup({ display = { show_on_open = on, terminal_probe = false }, tree = false })
    view.register(cfg)
    return cfg
  end

  -- macOS: /tmp is a link to /private/tmp, and a buffer name is the resolved one.
  local function real(path)
    return vim.fs.normalize(vim.uv.fs_realpath(path) or path)
  end

  local function text()
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  end

  local draws, clears = {}, 0
  local saved = {
    capability = terminal.capability,
    draw = terminal.draw,
    clear = terminal.clear,
    is_showing = terminal.is_showing,
  }
  local showing = false
  terminal.capability = function()
    return { ok = true }
  end
  terminal.draw = function(file, row, col, cols, rows)
    draws[#draws + 1] = { file = file, row = row, col = col, cols = cols, rows = rows }
    showing = true
    return true
  end
  terminal.clear = function()
    clears = clears + 1
    showing = false
  end
  terminal.is_showing = function()
    return showing
  end

  local function settle()
    vim.wait(20, function()
      return false
    end)
  end

  local ok, failure = pcall(H.tmpdir, function(dir)
    -- ── off by default ─────────────────────────────────────────────────────
    H.eq(require("images.config.DEFAULTS").display.show_on_open, false, "the option is off by default")
    setup(nil)
    write(dir .. "/off.png", PNG)
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/off.png"))
    H.contains(text(), "PNG", "off: the bytes are read as before")
    H.eq(view.file_of(0), nil, "off: not a picture buffer")
    vim.cmd("bwipeout!")

    -- ── svg is never taken, whatever the case ──────────────────────────────
    local patterns = table.concat(view.patterns({ "png", "svg", "SVG", "jpg", "bad ext" }), " ")
    H.eq(patterns, "*.[pP][nN][gG] *.[jJ][pP][gG]", "svg and malformed extensions are left out")

    setup(true)
    write(dir .. "/pic.svg", "<svg xmlns='http://www.w3.org/2000/svg'/>")
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/pic.svg"))
    H.contains(text(), "<svg", "svg stays text")
    H.eq(view.file_of(0), nil, "svg is no picture buffer")
    vim.cmd("bwipeout!")

    -- ── on: the picture instead of the bytes, and the file is never written ──
    local file = dir .. "/pic.PNG"
    write(file, PNG)
    vim.cmd.edit(vim.fn.fnameescape(file))
    local buf = vim.api.nvim_get_current_buf()
    H.falsy(text():find("IHDR", 1, true), "no bytes in the buffer")
    H.contains(text(), "1x1 px", "the description names the size")
    H.eq(vim.bo[buf].buftype, "nofile", "nothing to write")
    H.falsy(vim.bo[buf].modifiable, "not editable")
    H.falsy(vim.bo[buf].modified, "not modified")
    H.falsy(pcall(vim.cmd, "write"), ":w is refused")
    H.falsy(pcall(vim.cmd, "write!"), ":w! is refused")
    H.eq(read(file), PNG, "the file is byte for byte what it was")

    settle()
    H.eq(#draws, 1, "drawn once")
    H.eq(real(draws[1].file), real(file), "…the opened file")
    -- The cursor on the line naming the size, not on the path.
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    H.eq(real(require("images.resolve").under_cursor().path), real(file), ":Image commands mean the shown file")

    -- A window that only moved the cursor redraws nothing.
    vim.api.nvim_exec_autocmds("BufEnter", { buffer = buf })
    settle()
    H.eq(#draws, 1, "nothing moved, nothing redrawn")
    -- The cells were repainted: drawn again.
    vim.api.nvim_exec_autocmds("VimResized", {})
    settle()
    H.eq(#draws, 2, "drawn again after a resize")

    -- ── two windows, two pictures: neither removes the other ───────────────
    local second = dir .. "/second.jpg"
    write(second, PNG)
    draws, clears = {}, 0
    vim.cmd("vsplit " .. vim.fn.fnameescape(second))
    settle()
    H.eq(#draws, 2, "both windows drawn")
    H.eq(clears, 1, "one clear before the round, none between the two")
    vim.cmd("only")

    -- ── leaving the picture removes it ─────────────────────────────────────
    settle()
    draws, clears = {}, 0
    vim.cmd("enew")
    settle()
    H.eq(clears, 1, "the picture is removed with its window")
    H.eq(#draws, 0, "nothing drawn over the other buffer")

    -- ── ++bin: the bytes, in an ordinary buffer ────────────────────────────
    vim.cmd.edit(vim.fn.fnameescape(file))
    H.eq(real(view.file_of(0)), real(file), "back in the picture buffer")
    -- ── :w <other file>: the description never lands in a file ─────────────
    local other = dir .. "/other.png"
    local damaged = {}
    for _, command in ipairs({ "write!", "1,1write!", "write >>", "wq!" }) do
      write(other, PNG)
      vim.cmd("split")
      local wrote, write_err = pcall(vim.cmd, command .. " " .. vim.fn.fnameescape(other))
      if read(other) ~= PNG then damaged[#damaged + 1] = command end
      if wrote then damaged[#damaged + 1] = command .. " is silent" end
      if not wrote then H.contains(tostring(write_err), "++bin", command .. ": the message says what to do") end
      vim.cmd("silent! only!")
    end
    H.eq(table.concat(damaged, ", "), "", "another picture is not overwritten with the description")
    H.eq(real(view.file_of(0)), real(file), "still the picture buffer")

    -- ── :saveas <other file>: refused as well, and the buffer keeps its name ──
    local picture = vim.api.nvim_get_current_buf()
    local before = vim.api.nvim_buf_get_name(picture)
    ---@return table<string, boolean>  the buffers by name, and whether each is listed
    local function buffers()
      local out = {}
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        out[vim.api.nvim_buf_get_name(b)] = vim.bo[b].buflisted
      end
      return out
    end
    local fresh, waiting = dir .. "/fresh.png", dir .. "/waiting.png"
    write(other, PNG)
    write(waiting, PNG)
    vim.cmd("badd " .. vim.fn.fnameescape(waiting)) -- a listed buffer nobody has loaded yet
    local listed_before = vim.tbl_count(vim.tbl_filter(function(l)
      return l
    end, buffers()))
    for _, case in ipairs({ { "saveas", fresh }, { "saveas!", other }, { "saveas!", waiting }, { "keepalt saveas", fresh } }) do
      local label = case[1] .. " " .. vim.fn.fnamemodify(case[2], ":t")
      local saved_as, saveas_err = pcall(vim.cmd, case[1] .. " " .. vim.fn.fnameescape(case[2]))
      H.falsy(saved_as, label .. " is refused")
      H.contains(tostring(saveas_err), "++bin", label .. ": the message says what to do")
      H.eq(vim.api.nvim_get_current_buf(), picture, label .. ": the same buffer")
      H.eq(real(vim.api.nvim_buf_get_name(picture)), real(before), label .. ": under its old name")
      H.eq(real(view.file_of(0)), real(file), label .. ": still showing the picture")
      H.eq(vim.bo.buftype, "nofile")
      H.eq(
        vim.tbl_count(vim.tbl_filter(function(l)
          return l
        end, buffers())),
        listed_before,
        label .. ": no buffer more or less in the list"
      )
    end
    -- typed, not called: there an error does not end the command
    vim.api.nvim_feedkeys(vim.keycode(":silent! saveas " .. vim.fn.fnameescape(fresh) .. "<CR>"), "xt", false)
    H.eq(real(vim.api.nvim_buf_get_name(picture)), real(before), "typed: under its old name")
    H.eq(vim.uv.fs_stat(fresh), nil, "no file came into being")
    H.eq(read(other), PNG, "an existing file is not overwritten")
    H.eq(read(waiting), PNG, "nor the one of a listed buffer")
    H.eq(read(file), PNG, "nor the picture itself")
    draws = {}
    vim.api.nvim_exec_autocmds("VimResized", {})
    settle()
    H.eq(#draws, 1, "the picture is still drawn")
    H.falsy(pcall(vim.cmd, "write"), ":w is refused as before")
    -- a buffer renamed on purpose is left alone
    vim.cmd("file " .. vim.fn.fnameescape(fresh))
    H.falsy(pcall(vim.cmd, "write! " .. vim.fn.fnameescape(other)))
    H.eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(picture), ":t"), "fresh.png", ":file keeps its effect")
    H.falsy(pcall(vim.cmd, "saveas! " .. vim.fn.fnameescape(other)))
    H.eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(picture), ":t"), "fresh.png", "...after a refused :saveas too")
    vim.cmd("file " .. vim.fn.fnameescape(before))

    vim.cmd("edit ++bin")
    H.contains(text(), "IHDR", "++bin reads the bytes")
    H.eq(vim.bo.buftype, "", "an ordinary buffer again")
    H.ok(vim.bo.modifiable, "editable")
    H.falsy(vim.bo.modified, "freshly read")
    vim.cmd("silent! undo")
    H.contains(text(), "IHDR", "reading the file cannot be undone")
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { "typed" })
    vim.cmd("silent! undo")
    H.falsy(text():find("typed", 1, true), "an edit can")
    H.eq(view.file_of(0), nil, "no longer a picture buffer")
    vim.cmd("silent write!")
    H.eq(read(file), PNG, "writing the bytes back changes nothing")
    vim.fn.delete(other)
    vim.cmd("silent write " .. vim.fn.fnameescape(other))
    H.eq(read(other), PNG, "...and the bytes can be written to another file")

    -- ── `nvim -b`: the buffer is binary already, the bytes come unchanged ────
    vim.cmd("bwipeout!")
    vim.cmd("setglobal binary")
    local binary = dir .. "/binary.png"
    write(binary, PNG)
    vim.cmd.edit(vim.fn.fnameescape(binary))
    H.contains(text(), "IHDR", "-b reads the bytes")
    vim.cmd("silent write!")
    H.eq(read(binary), PNG, "…and writes them back unchanged")
    -- `:set`, both values: the buffers after this one copy the global one.
    vim.cmd("set nobinary")
    H.falsy(vim.go.binary, "no longer -b")
    vim.cmd("enew!")

    -- ── a draw that fails is reported once, not on every repaint ────────────
    local messages = 0
    local notifier = require("lib.nvim.notify")
    local create_orig = notifier.create
    notifier.create = function()
      return {
        error = function()
          messages = messages + 1
        end,
      }
    end
    local draw_double = terminal.draw
    terminal.draw = function()
      return false, "no terminal"
    end
    vim.cmd("enew!")
    local broken = dir .. "/broken.png"
    write(broken, PNG)
    vim.cmd.edit(vim.fn.fnameescape(broken))
    settle()
    vim.api.nvim_exec_autocmds("VimResized", {})
    settle()
    vim.api.nvim_exec_autocmds("VimResized", {})
    settle()
    terminal.draw, notifier.create = draw_double, create_orig
    H.eq(messages, 1, "one message for three attempts")

    -- ── a new file is an ordinary empty buffer ─────────────────────────────
    vim.cmd("enew")
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/new.png"))
    H.eq(text(), "", "empty")
    H.eq(vim.bo.buftype, "", "writable")

    -- ── ++bin: names that begin with ` & ( ) ; ^ ─────────────────────────
    -- Windows reads none of them behind a backslash separator, so this is where Windows was red.
    local open_literal = require("lib.nvim.buffer.open_literal")
    for i, c in ipairs({ "`", "&", "(", ")", ";", "^" }) do
      local folder = dir .. "/" .. c .. "dir" .. i
      vim.fn.mkdir(folder, "p")
      local odd = folder .. "/" .. c .. "name.png"
      write(odd, PNG)
      vim.cmd("enew!")
      open_literal(odd)
      vim.cmd("edit ++bin")
      H.contains(text(), "IHDR", "++bin reads " .. c .. "name.png in " .. c .. "dir")
      vim.cmd("bwipeout!")
    end
    -- Elsewhere a backslash is part of a name. A pretended Windows shows what the command is given: it has to
    -- read "slash/`name.png", and not the file whose name holds the backslash itself.
    if vim.fn.has("win32") == 0 then
      local platform = "lib.nvim.cross.platform.is_windows"
      local real_platform = package.loaded[platform]
      vim.fn.mkdir(dir .. "/slash", "p")
      write(dir .. "/slash/`name.png", "with slashes")
      write(dir .. "/slash\\`name.png", "with a backslash")
      vim.cmd("enew!")
      open_literal(dir .. "/slash\\`name.png")
      package.loaded[platform] = function()
        return true
      end
      local read_ok, read_err = pcall(vim.cmd, "edit ++bin")
      package.loaded[platform] = real_platform
      H.ok(read_ok, tostring(read_err))
      H.contains(text(), "with slashes", "on Windows the separator of the command is /")
      vim.cmd("bwipeout!")
    end

    -- ── ++bin: a `$NAME` in the path ───────────────────────────────────────
    do
      vim.env.IMAGES_SPEC_VAR = "val"
      local folder = dir .. "/$IMAGES_SPEC_VAR"
      vim.fn.mkdir(folder, "p")
      local odd = folder .. "/$IMAGES_SPEC_VAR.png"
      write(odd, PNG)
      vim.cmd("enew!")
      open_literal(odd)
      local tmp = vim.fs.dirname(vim.fn.tempname())
      local copies = #vim.fn.readdir(tmp)
      vim.cmd("edit ++bin")
      H.contains(text(), "IHDR", "++bin reads $NAME.png in $NAME")
      H.eq(#vim.fn.readdir(tmp), copies, "no copy is left behind")
      vim.cmd("bwipeout!")
      vim.env.IMAGES_SPEC_VAR = nil
    end

    -- ── ++bin: a read that fails leaves nothing that could be written over the file ──
    do
      local path = dir .. "/unreadable.png"
      write(path, PNG)
      vim.cmd("enew!")
      open_literal(path)
      -- the command is given a name that is not there; the file itself stays
      local escape = vim.fn.fnameescape
      vim.fn.fnameescape = function(name)
        return escape(name .. ".gone")
      end
      local said, real_notify = {}, vim.notify
      vim.notify = function(message)
        said[#said + 1] = tostring(message)
      end
      local read_ok, read_err = pcall(vim.cmd, "edit ++bin")
      vim.fn.fnameescape = escape
      settle()
      vim.notify = real_notify
      H.ok(read_ok, tostring(read_err))
      H.contains(table.concat(said, "\n"), "could not read", "the failure is said")
      H.contains(text(), "could not be read", "the buffer says so")
      H.eq(vim.bo.modified, false, "not modified")
      H.eq(vim.bo.modifiable, false, "not modifiable")
      for _, command in ipairs({ "write", "write!" }) do
        H.eq(pcall(vim.cmd, command), false, command .. " is refused")
      end
      H.eq(read(path), PNG, "the file still has its bytes")
      vim.cmd("edit ++bin")
      H.contains(text(), "IHDR", "a second try reads it")
      H.eq(vim.bo.modifiable, true, "an ordinary buffer again")
      vim.cmd("bwipeout!")
    end

    -- ── turning it off again removes the autocmds ──────────────────────────
    setup(false)
    H.eq(#vim.api.nvim_get_autocmds({ group = "images.buffer_view" }), 0, "no autocmds left")
  end)

  terminal.capability, terminal.draw = saved.capability, saved.draw
  terminal.clear, terminal.is_showing = saved.clear, saved.is_showing
  view.register(config.setup({ tree = false }))
  vim.cmd("silent! %bwipeout!")
  if not ok then error(failure, 0) end
end
