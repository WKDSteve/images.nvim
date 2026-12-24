-- TESTS/file_replace_spec.lua — replacing a file that is more than a name in a folder.
--
-- Through `images.paste.move_file`, the way `:Image replace` writes. Real files in a temporary folder.

---@param H table harness from TESTS/harness.lua
return function(H)
  local move = require("images.paste").move_file
  local uv = vim.uv

  ---@param path string
  ---@param text string
  local function write(path, text)
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end
  ---@param path string
  ---@return string
  local function read(path)
    local fd = assert(io.open(path, "rb"))
    local text = fd:read("*a")
    fd:close()
    return text
  end

  H.tmpdir(function(dir)
    local src = dir .. "/src.png"

    -- ── a program has the target open (Windows): no rename onto it succeeds ──
    write(dir .. "/open.png", "old")
    write(src, "new")
    local real_rename = uv.fs_rename
    ---@diagnostic disable-next-line: duplicate-set-field
    uv.fs_rename = function()
      return nil, "EPERM: operation not permitted", "EPERM"
    end
    local called, ok = pcall(move, src, dir .. "/open.png")
    uv.fs_rename = real_rename
    H.ok(called and ok, "a target that cannot be renamed over is written into")
    H.eq(read(dir .. "/open.png"), "new", "...with the new picture")
    H.eq(uv.fs_stat(src), nil, "...and the temporary file is gone")
    H.eq(#vim.fn.readdir(dir), 1, "...no staging file either")

    -- ── a second name of the same file ───────────────────────────────────────
    write(dir .. "/one.png", "old")
    if uv.fs_link(dir .. "/one.png", dir .. "/two.png") then
      write(src, "new")
      H.ok(move(src, dir .. "/one.png"), "a file with two names is replaced")
      H.eq(read(dir .. "/two.png"), "new", "...under both")
    end

    -- ── the disk is full while a file with two names is written ───────────────
    write(dir .. "/full.png", "old picture")
    if uv.fs_link(dir .. "/full.png", dir .. "/full2.png") then
      write(src, "new")
      local real_write, real_copy, writes = uv.fs_write, uv.fs_copyfile, 0
      ---@diagnostic disable-next-line: duplicate-set-field
      uv.fs_write = function(fd, data, offset)
        writes = writes + 1
        if writes == 1 then return real_write(fd, data:sub(1, 2), offset) end
        if writes == 2 then return nil, "ENOSPC: no space left on device", "ENOSPC" end
        return real_write(fd, data, offset)
      end
      -- as libuv does it: a copy that fails takes the target with it
      ---@diagnostic disable-next-line: duplicate-set-field
      uv.fs_copyfile = function(_, to)
        uv.fs_unlink(to)
        return nil, "ENOSPC: no space left on device", "ENOSPC"
      end
      local called_full, moved, err = pcall(move, src, dir .. "/full.png")
      uv.fs_write, uv.fs_copyfile = real_write, real_copy
      H.ok(called_full and not moved, "a full disk is a failure")
      H.contains(tostring(err), "ENOSPC", "...with its reason")
      H.ok(uv.fs_stat(dir .. "/full.png"), "...the picture is still there")
      H.eq(read(dir .. "/full.png"), "old picture", "...and as it was")
      H.eq(read(dir .. "/full2.png"), "old picture", "...under both names")
      H.ok(uv.fs_stat(src), "...and so is the new one")
      uv.fs_unlink(src)
    end

    -- ── a symbolic link ──────────────────────────────────────────────────────
    write(dir .. "/real.png", "old")
    if uv.fs_symlink(dir .. "/real.png", dir .. "/link.png") then
      write(src, "new")
      H.ok(move(src, dir .. "/link.png"), "a link is replaced")
      H.eq(read(dir .. "/real.png"), "new", "...in the file it points to")
      H.eq(uv.fs_lstat(dir .. "/link.png").type, "link", "...and stays a link")
    end

    -- ── a write-protected file ───────────────────────────────────────────────
    write(dir .. "/protected.png", "old")
    uv.fs_chmod(dir .. "/protected.png", 292) -- 0444
    if not uv.fs_access(dir .. "/protected.png", "W") then -- root may write everything
      write(src, "new")
      local moved, err = move(src, dir .. "/protected.png")
      H.falsy(moved, "a write-protected file is not replaced")
      H.contains(err or "", "write-protected", "...and the reason is named")
      H.eq(read(dir .. "/protected.png"), "old", "...it is as it was")
    end
    uv.fs_chmod(dir .. "/protected.png", 420)
  end)
end
