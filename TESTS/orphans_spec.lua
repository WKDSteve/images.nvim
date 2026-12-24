-- TESTS/orphans_spec.lua — finding orphaned images in the target directory.
--
-- Needs a real filesystem and a named buffer (target_dir depends on
-- `nvim_buf_get_name`), so it is not a pure module like gallery/resolve/info —
-- but still testable without a terminal, which is what this shows.

---@param H table harness from TESTS/harness.lua
return function(H)
  local orphans = require("images.orphans")
  require("images.config").setup(nil) -- default paste.dir = "assets"

  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  vim.fn.mkdir(root .. "/assets", "p")

  ---@param path string
  local function touch(path)
    local fd = assert(io.open(path, "wb"))
    fd:write("x")
    fd:close()
  end

  touch(root .. "/assets/a.png")
  touch(root .. "/assets/b.png")
  touch(root .. "/assets/notes.txt") -- not an image file, must be ignored

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, root .. "/doc.md")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![a](assets/a.png)" })
  -- A buffer name is only anchored on disk after the first write/:write; but
  -- `resolve.to_path` merely runs `fs_stat` on the computed path, which already
  -- follows from the (as yet unsaved) name.

  -- ── a.png is referenced, b.png is not ────────────────────────────────────
  local found = orphans.find(buf)
  H.eq(#found, 1, "exactly one image is orphaned")
  H.eq(found[1].rel, "b.png", "…namely the unreferenced one")

  -- ── Once linked, nothing is orphaned any more ────────────────────────────
  vim.api.nvim_buf_set_lines(buf, 1, 1, false, { "![b](assets/b.png)" })
  found = orphans.find(buf)
  H.eq(#found, 0, "both referenced -> no orphans left")

  -- ── No target directory: no error, an empty list ─────────────────────────
  local other_root = vim.fn.tempname()
  vim.fn.mkdir(other_root, "p")
  local other_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(other_buf, other_root .. "/doc.md")
  found = orphans.find(other_buf)
  H.eq(#found, 0, "a missing target directory yields an empty list, not an error")

  -- ── A target directory that cannot be read is named, not taken for empty ──
  local real_scandir = vim.uv.fs_scandir
  local said = {}
  ---@diagnostic disable: duplicate-set-field
  vim.uv.fs_scandir = function(dir)
    if vim.endswith(dir, "/assets") then return nil, "EACCES: " .. dir, "EACCES" end
    return real_scandir(dir)
  end
  local notifier = require("lib.nvim.notify")
  local real_create = notifier.create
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
  local before = vim.api.nvim_get_current_buf()
  vim.api.nvim_set_current_buf(buf)
  local ran, run_err = pcall(function()
    require("images").orphans()
    H.searched()
  end)
  vim.api.nvim_set_current_buf(before)
  vim.uv.fs_scandir, notifier.create = real_scandir, real_create
  H.ok(ran, tostring(run_err))
  H.eq(#said, 1, "one message")
  H.contains(said[1] or "", "warn cannot look for orphaned images, folder not readable: ")
  H.contains(vim.fs.normalize(said[1] or ""), "/assets")

  -- ── Non-image files are not counted ──────────────────────────────────────
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
  found = orphans.find(buf)
  local rels = {}
  for _, o in ipairs(found) do
    rels[o.rel] = true
  end
  H.falsy(rels["notes.txt"], "notes.txt is not an image and does not appear")
  H.ok(rels["a.png"] and rels["b.png"], "both images are now unreferenced")

  -- ── Every way to link a file counts: this list is offered for deletion ───
  touch(root .. "/assets/my pic.png")
  touch(root .. "/assets/x,y.png")
  for line, used in pairs({
    ["![](assets/my%20pic.png)"] = "my pic.png",
    ["![](<assets/my pic.png>)"] = "my pic.png",
    ["![](./assets/a.png)"] = "a.png",
    ['![](assets/a.png "a title")'] = "a.png",
    ["[pic]: assets/a.png"] = "a.png",
    ['<img src="assets/a.png">'] = "a.png",
    ["<img src=assets/a.png>"] = "a.png",
    ['<IMG SRC="assets/a.png">'] = "a.png",
    ["<IMG Src='assets/a.png'>"] = "a.png",
    ["<img src=assets/a.png alt=shot>"] = "a.png",
    ["![[a.png]]"] = "a.png",
    -- srcset: every entry, with and without a size, whatever separates them
    ['<img srcset="assets/a.png">'] = "a.png",
    ['<img srcset="x.png 1x, assets/a.png 2x">'] = "a.png",
    ['<img srcset="x.png 480w,assets/a.png 800w">'] = "a.png",
    ['<img srcset="x.png,assets/a.png">'] = "a.png",
    ["<IMG SRCSET='assets/a.png 1.5x, x.png 2x'>"] = "a.png",
    ["<source srcset=assets/a.png>"] = "a.png",
    ['<img srcset="x.png 1x, assets/my%20pic.png 2x">'] = "my pic.png",
    ['<img srcset="x.png 1x, assets/my pic.png 2x">'] = "my pic.png",
    ['<img srcset="x.png 1x, assets/x,y.png 2x">'] = "x,y.png",
    ['<img srcset="\n  x.png 1x,\n  assets/a.png 2x\n">'] = "a.png",
    -- a tag or an attribute that goes over several lines
    ['<img\n  src\n  =\n  "assets/a.png"\n>'] = "a.png",
    ['<img src="\n    assets/a.png\n  ">'] = "a.png",
    ['<img src="assets/\na.png">'] = "a.png",
    ['<img src="assets/\n     a.png">'] = "a.png",
    ['<img src="assets/my\n  pic.png">'] = "my pic.png",
    ["<img src=\nassets/a.png>"] = "a.png",
  }) do
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(line, "\n"))
    local left = {}
    for _, o in ipairs(orphans.find(buf)) do
      left[o.rel] = true
    end
    H.falsy(left[used], used .. " is linked by " .. line)
    H.ok(left["b.png"], "...and b.png is not")
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![](assets/a.png)" })
  for _, dir in ipairs({ "assets/", "./assets", "sub/../assets" }) do
    require("images.config").setup({ paste = { dir = dir } })
    local left = {}
    for _, o in ipairs(orphans.find(buf)) do
      left[#left + 1] = o.rel
    end
    H.eq(table.concat(left, ","), "b.png,my pic.png,x,y.png", "paste.dir written as " .. dir)
  end
  require("images.config").setup(nil)

  pcall(vim.api.nvim_buf_delete, buf, { force = true })
  pcall(vim.api.nvim_buf_delete, other_buf, { force = true })

  -- ── delete: a real success/failure signal, not a bare pcall (ERR-03) ─────
  -- `vim.uv.fs_unlink`'s synchronous form returns `nil, err` on failure
  -- rather than raising, so `pcall` around it alone is always `true`.
  do
    local path = root .. "/assets/a.png" -- still on disk from above
    local stamp = orphans.stamp(path)
    local ok, err = orphans.delete(path, "another")
    H.falsy(ok, "a file that is not the one that was judged stays")
    H.contains(err or "", "has changed")
    H.ok(vim.uv.fs_stat(path))
    local unlink = vim.uv.fs_unlink
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.uv.fs_unlink = function()
      return nil, "EPERM: not permitted", "EPERM"
    end
    ok, err = orphans.delete(path, stamp)
    vim.uv.fs_unlink = unlink
    H.falsy(ok, "a file that could not be deleted is no success")
    H.contains(err or "", "EPERM")
    ok, err = orphans.delete(path, stamp)
    H.ok(ok, "deleting an existing file reports success" .. (err and (" (" .. tostring(err) .. ")") or ""))
    H.eq(vim.uv.fs_stat(path), nil, "…and the file is actually gone")

    local ok2, err2 = orphans.delete(path, stamp)
    H.falsy(ok2, "deleting the same path again reports failure, not a false success")
    H.ok(type(err2) == "string" and #err2 > 0, "…with a reason: " .. tostring(err2))
  end
end
