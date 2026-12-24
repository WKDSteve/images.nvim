-- TESTS/orphans_trash_spec.lua — `:Image orphans` moves an image to the trash of the system, `:Image! orphans` deletes
-- it for good, and nothing falls back from the first to the second. The trash is a double: a folder.

---@param H table harness from TESTS/harness.lua
return function(H)
  H.git_ignores()
  local index = require("images.orphan_index")
  local orphans = require("images.orphans")
  local images = require("images")
  local dialog = require("lib.nvim.ui.dialog")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local root = index.norm(vim.uv.fs_realpath(base) or base)
  local function write(rel, text)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text or "x")
    fd:close()
    return path
  end
  write(".git/config", "[core]\n")
  write("docs/doc.md", "nothing\n")
  vim.fn.mkdir(root .. "/dist/bin", "p") -- not searched
  local pic = write("docs/assets/pic.png")
  local buf = vim.fn.bufadd(root .. "/docs/doc.md")
  vim.fn.bufload(buf)
  local buf_before = vim.api.nvim_get_current_buf()
  vim.api.nvim_set_current_buf(buf)

  ---@type fun(path: string, cb: fun(ok: boolean, err?: string))
  local send
  local sent = {}
  local bin = {
    trash = function(path, cb)
      sent[#sent + 1] = path
      send(path, cb)
    end,
  }
  local function works(path, cb)
    local moved = vim.uv.fs_rename(path, root .. "/dist/bin/" .. vim.fs.basename(path))
    cb(moved == true)
  end
  local said, asked, answer = {}, {}, nil
  local unprompted, typed_left, typed_at_list ---@type boolean|nil, integer|nil, integer|nil
  local typed ---@type string|nil  keys that come in while the list is shown
  local before = {
    trash = package.loaded["lib.nvim.fs.trash"],
    recycle_bin = package.loaded["lib.nvim.fs.trash.recycle_bin"],
    preload = package.preload["lib.nvim.fs.trash"],
    kit = package.loaded["ui.kit"],
    notify = vim.notify,
    yesno = dialog.yesno,
    uis = vim.api.nvim_list_uis,
    unlink = vim.uv.fs_unlink,
  }
  local unlinked = {}
  ---@diagnostic disable: duplicate-set-field
  package.loaded["lib.nvim.fs.trash"] = bin
  package.loaded["lib.nvim.fs.trash.recycle_bin"] = {} -- the double loses nothing, on Windows neither
  package.loaded["ui.kit"] = {
    select = function(o)
      typed_at_list = vim.fn.getchar(1)
      if typed then vim.api.nvim_feedkeys(vim.keycode(typed), "nt", false) end
      o.on_select(o.items[1])
    end,
  }
  vim.notify = function(message, level)
    said[#said + 1] = { message = message, level = level, fast = vim.in_fast_event() }
  end
  dialog.yesno = function(question, label, cb, opts)
    asked[#asked + 1] = question .. " | " .. label
    answer = cb
    unprompted, typed_left = opts and opts.unprompted, vim.fn.getchar(1)
  end
  vim.uv.fs_unlink = function(path, ...)
    unlinked[#unlinked + 1] = path
    return before.unlink(path, ...)
  end

  ---@param opts? { permanent?: boolean }
  local function ask(opts)
    said, asked, sent, unlinked, answer = {}, {}, {}, {}, nil
    images.orphans(opts)
    H.searched()
  end
  ---What is said once the answer to the question took effect.
  ---@return string message
  ---@return integer level
  local function hear()
    H.ok(
      vim.wait(5000, function()
        return #said > 0
      end, 5),
      "something is said"
    )
    return said[1].message, said[1].level
  end
  local ERROR, WARN = vim.log.levels.ERROR, vim.log.levels.WARN

  local ran, failure = pcall(function()
    -- ── the trash takes it ──────────────────────────────────────────────────
    send = works
    ask()
    H.eq(asked[1], "Move 'pic.png' to the trash? | move to the trash")
    H.eq(#sent, 0, "nothing before the answer")
    answer(false)
    H.eq(#sent, 0, "nor after a no")
    ask()
    answer(true)
    H.searched()
    H.contains((hear()), "moved to the trash: pic.png")
    H.eq(table.concat(sent, "|"), pic)
    H.eq(#unlinked, 0, "nothing is deleted for good")
    H.eq(vim.uv.fs_stat(pic), nil)
    H.ok(vim.uv.fs_stat(root .. "/dist/bin/pic.png"))

    -- ── it does not: the file stays, and the message names the other way ─────
    for _, case in ipairs({
      {
        "it fails",
        function(_, cb)
          cb(false, "gio: no such device\r\n  second line\n")
        end,
        "gio: no such device second line",
      },
      {
        "it cannot be started",
        function()
          error("ENOENT: gio")
        end,
        "ENOENT: gio",
      },
      {
        "it says yes and does nothing",
        function(_, cb)
          cb(true)
        end,
        "the file is still there",
      },
    }) do
      write("docs/assets/pic.png")
      send = case[2]
      ask()
      answer(true)
      H.searched()
      local message, level = hear()
      H.eq(level, ERROR, case[1])
      H.contains(message, "not moved to the trash: pic.png (", case[1])
      H.contains(message, case[3], case[1])
      H.contains(message, "`:Image! orphans` deletes for good", case[1])
      H.falsy(message:find("[\r\n]"), "in one line")
      H.ok(vim.uv.fs_stat(pic), case[1] .. ": the file stays")
      H.eq(#unlinked, 0, case[1])
      H.eq(#said, 1)
    end
    -- lib.nvim says that there is no trash for it, or where it put the file
    write("docs/assets/pic.png")
    send = function(path, cb)
      cb(false, "there is no trash for it", { ok = false, no_trash = "put back", path = path })
    end
    ask()
    answer(true)
    H.searched()
    H.contains(
      (hear()),
      "not moved to the trash: pic.png (there is no trash for it), left where it is; `:Image! orphans` deletes for good"
    )
    H.ok(vim.uv.fs_stat(pic))
    H.eq(#asked, 1, "nothing is asked again")
    local kept = pic .. ".keep-1-2"
    send = function(path, cb)
      vim.uv.fs_rename(path, kept)
      cb(false, "nobody can tell", { ok = false, path = kept })
    end
    ask()
    answer(true)
    H.searched()
    H.contains((hear()), "not moved to the trash: pic.png (nobody can tell), it lies at " .. kept .. " now")
    H.falsy(hear():find("left where", 1, true))
    vim.uv.fs_rename(kept, pic)

    -- a lib.nvim that does not look after it: Windows deletes for good where a drive has no Recycle Bin
    local win, wsl = package.loaded["lib.nvim.cross.platform.is_windows"], package.loaded["lib.nvim.cross.platform.is_wsl"]
    local preload = package.preload["lib.nvim.fs.trash.recycle_bin"]
    local real_path, stat = vim.uv.fs_realpath, vim.uv.fs_stat
    package.loaded["lib.nvim.fs.trash.recycle_bin"] = nil
    package.preload["lib.nvim.fs.trash.recycle_bin"] = function()
      error("no such module")
    end
    local on, lies_at, volumes ---@type string, string, table<string, { dev: integer, type: string }>
    package.loaded["lib.nvim.cross.platform.is_windows"] = function()
      return on == "windows"
    end
    package.loaded["lib.nvim.cross.platform.is_wsl"] = function()
      return on == "wsl"
    end
    local checked, why = pcall(function()
      vim.uv.fs_realpath = function(path)
        return path == "the image" and lies_at or real_path(path)
      end
      vim.uv.fs_stat = function(path, ...)
        if path == lies_at:gsub("\\", "/") then return { dev = 1, type = "file" } end
        if volumes[path] then return volumes[path] end
        if path:find("^%a:/$") or path:find("^%a:/%$Recycle%.Bin$") then return nil end -- not a drive of this machine
        return stat(path, ...)
      end
      local drive, folder = { dev = 1, type = "directory" }, { dev = 1, type = "directory" }
      on = "windows"
      for _, case in ipairs({
        { "C:\\a\\pic.png", { ["C:/"] = drive, ["C:/$Recycle.Bin"] = folder } },
        { "E:\\a\\pic.png", { ["E:/"] = drive }, "no Recycle Bin was found" },
        { "\\\\server\\share\\pic.png", {}, "no drive of this computer" }, -- also behind a letter of its own
        -- another volume in a folder of C:
        { "C:\\mounted\\pic.png", { ["C:/"] = { dev = 2 }, ["C:/$Recycle.Bin"] = folder }, "no Recycle Bin was found" },
      }) do
        lies_at, volumes = case[1], case[2]
        local reason = orphans.without_trash("the image")
        if case[3] then
          H.contains(reason or "", case[3], case[1])
        else
          H.eq(reason, nil, case[1])
        end
      end
      on = "wsl"
      local mounts = orphans.MOUNTS
      orphans.MOUNTS =
        write("dist/mounts", "/dev/sdc / ext4 rw 0 0\nC:\\134 /mnt/c 9p rw 0 0\nD: /mnt/my\\040drive drvfs rw 0 0\n")
      for at, expected in pairs({
        ["/home/a/pic.png"] = false,
        ["/mnt/c/pic.png"] = true,
        ["/mnt/my drive/pic.png"] = true,
        ["/mnt/cc/pic.png"] = false,
      }) do
        lies_at = at
        H.eq(orphans.without_trash("the image") ~= nil, expected, at)
      end
      orphans.MOUNTS = mounts
      on = "linux"
      H.eq(orphans.without_trash("the image"), nil, "elsewhere the trash refuses what it cannot take")
      vim.uv.fs_realpath, vim.uv.fs_stat = real_path, stat

      -- nothing is offered, and nothing is handed over by anybody else
      send = works
      local without_trash = orphans.without_trash
      orphans.without_trash = function()
        return "no bin"
      end
      ask()
      H.eq(#asked, 0, "the question would promise a trash")
      H.contains((hear()), "no trash for pic.png (no bin), left where it is; `:Image! orphans` deletes for good")
      local err
      orphans.trash(pic, orphans.stamp(pic), function(_, reason)
        err = reason
      end)
      vim.wait(1000, function()
        return err ~= nil
      end, 1)
      H.eq(err, "no bin")
      H.eq(#sent, 0)
      vim.api.nvim_list_uis = function()
        return { {} }
      end
      ask({ permanent = true })
      H.eq(#asked, 1, "for good is no question of the trash")
      vim.api.nvim_list_uis = before.uis
      orphans.without_trash = without_trash
    end)
    vim.uv.fs_realpath, vim.uv.fs_stat = real_path, stat
    package.loaded["lib.nvim.cross.platform.is_windows"], package.loaded["lib.nvim.cross.platform.is_wsl"] = win, wsl
    package.preload["lib.nvim.fs.trash.recycle_bin"] = preload
    package.loaded["lib.nvim.fs.trash.recycle_bin"] = {}
    H.ok(checked, tostring(why))

    -- a lib.nvim without one
    for _, none in ipairs({ "empty", "missing" }) do
      package.loaded["lib.nvim.fs.trash"] = none == "empty" and {} or nil
      package.preload["lib.nvim.fs.trash"] = function()
        error("no such module")
      end
      ask()
      answer(true)
      H.searched()
      H.contains((hear()), "lib.nvim has no trash", none)
      H.ok(vim.uv.fs_stat(pic), "the file stays without a trash")
      H.eq(#unlinked, 0)
    end
    package.preload["lib.nvim.fs.trash"] = before.preload
    package.loaded["lib.nvim.fs.trash"] = bin

    -- it answers from a callback of libuv, where most of the editor may not be called, and twice
    send = function(path, cb)
      local timer = assert(vim.uv.new_timer())
      timer:start(1, 0, function()
        timer:close()
        works(path, cb)
        cb(false, "again")
      end)
    end
    ask()
    answer(true)
    H.searched()
    H.contains((hear()), "moved to the trash: pic.png")
    vim.wait(50)
    H.eq(#said, 1, "one answer")
    H.eq(said[1].fast, false, "on the main loop")

    -- ── not the image that was looked at: linked by now, another file, gone ───
    send = works
    for _, permanent in ipairs({ false, true }) do
      vim.api.nvim_list_uis = function()
        return { {} }
      end
      write("docs/assets/pic.png")
      ask({ permanent = permanent })
      local late = write("late.md", "pic.png")
      answer(true)
      H.searched()
      H.contains((hear()), "linked by now")
      vim.uv.fs_unlink(late)
      ask({ permanent = permanent })
      write("docs/assets/pic.png", "another picture")
      answer(true)
      H.searched()
      H.contains((hear()), "has changed since")
      H.contains(hear(), "left where it is; `:Image orphans` looks again")
      H.falsy(hear():find("deletes for good", 1, true), "no advice to delete a file nobody looked at")
      H.ok(vim.uv.fs_stat(pic), "a file written anew is not the one that was asked about")
      ask({ permanent = permanent })
      local st = assert(vim.uv.fs_stat(pic))
      vim.uv.fs_utime(pic, st.atime.sec, st.mtime.sec - 100)
      answer(true)
      H.searched()
      H.contains((hear()), "has changed since", "of the same size, by its time")
      ask({ permanent = permanent })
      vim.fn.delete(pic)
      answer(true)
      H.searched()
      H.falsy(hear():find("left where", 1, true), "there is nothing left")
      H.eq(#sent, 0, "the trash is handed nothing")
    end

    -- ── keys typed ahead answer nothing ─────────────────────────────────────
    write("docs/assets/pic.png")
    for _, permanent in ipairs({ false, true }) do
      typed = "l<CR>y"
      vim.api.nvim_feedkeys(vim.keycode("j<CR>l<CR>"), "nt", false)
      ask({ permanent = permanent })
      typed = nil
      H.eq(typed_at_list, 0, "what was typed during the search picks no image")
      H.eq(typed_left, 0, "what was typed before the question answers nothing")
      H.eq(unprompted, true, "and for a moment its letters do not either")
      answer(false)
    end

    -- ── for good: only on demand, after its own question, and never unasked ───
    write("docs/assets/pic.png")
    ask({ permanent = true })
    H.eq(asked[1], "Delete 'pic.png' for good? It does not go to the trash. | delete for good")
    answer(false)
    H.ok(vim.uv.fs_stat(pic), "a no keeps it")
    ask({ permanent = true })
    answer(true)
    H.searched()
    H.contains((hear()), "deleted for good: pic.png")
    H.eq(#sent, 0, "past the trash")
    H.eq(vim.uv.fs_stat(pic), nil)
    write("docs/assets/pic.png")
    vim.api.nvim_list_uis = function()
      return {}
    end
    ask({ permanent = true })
    H.eq(#asked, 0, "nobody could answer")
    local message, level = hear()
    H.contains(message, "without a user interface")
    H.eq(level, WARN)
    H.ok(vim.uv.fs_stat(pic))

    -- the safe answer is the first and the default one of the real dialog
    dialog.yesno = before.yesno
    local real_ask, shown = dialog.ask, nil
    dialog.ask = function(o)
      shown = o
    end
    vim.api.nvim_list_uis = function()
      return { {} }
    end
    images.orphans({ permanent = true })
    H.searched()
    dialog.ask = real_ask
    H.eq(shown and shown.default, 1)
    H.contains(shown and shown.choices or "", "&No\n")
  end)

  package.loaded["lib.nvim.fs.trash"], package.loaded["ui.kit"] = before.trash, before.kit
  package.preload["lib.nvim.fs.trash"] = before.preload
  package.loaded["lib.nvim.fs.trash.recycle_bin"] = before.recycle_bin
  vim.notify, dialog.yesno, vim.api.nvim_list_uis, vim.uv.fs_unlink = before.notify, before.yesno, before.uis, before.unlink
  ---@diagnostic enable: duplicate-set-field
  vim.api.nvim_set_current_buf(buf_before)
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete(root, "rf")
  H.ok(ran, tostring(failure))
end
