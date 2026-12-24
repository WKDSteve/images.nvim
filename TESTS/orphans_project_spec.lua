-- TESTS/orphans_project_spec.lua — `:Image orphans` asks every document of the project, and offers nothing for
-- deletion when it could not read them all.

---@param H table harness from TESTS/harness.lua
return function(H)
  local orphans = require("images.orphans")
  local index = require("images.orphan_index")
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
  vim.fn.mkdir(root .. "/.git", "p")
  write("docs/open.md", "nothing\n")
  write("docs/assets/pic.png")
  write("docs/assets/my pic.png")
  write("docs/assets/C#.png")
  write("docs/assets/a_b.png")
  write("docs/assets/a&b.png")
  write("docs/assets/left.png")

  local buf = vim.fn.bufadd(root .. "/docs/open.md")
  vim.fn.bufload(buf)

  ---@return string list the offered images
  ---@return string|nil reason
  local function found()
    local list, reason = orphans.find(buf)
    return table.concat(
      vim.tbl_map(function(o)
        return o.rel
      end, list),
      "|"
    ), reason
  end
  H.eq((found()), "C#.png|a&b.png|a_b.png|left.png|my pic.png|pic.png", "fixture: nothing is linked")
  H.eq(orphans.project_root(root .. "/docs"), root, "the repository is the project")

  -- ── every form of a link, in another document ─────────────────────────────
  for _, case in ipairs({
    { "sub/deep.md", "![](../docs/assets/pic.png)", "pic.png" },
    { "sub/deep.md", "[text](/docs/assets/pic.png)", "pic.png" },
    { "docs/other.md", "![](assets/my%20pic.png)", "my pic.png" },
    { "docs/other.md", "![](<assets/my pic.png>)", "my pic.png" },
    { "docs/other.md", "![](assets/C%23.png)", "C#.png" },
    { "docs/other.md", "![](assets/a\\_b.png)", "a_b.png" },
    { "docs/other.md", "![](\n  assets/pic.png)", "pic.png" },
    { "docs/other.md", '![](assets/pic.png\n  "a title")', "pic.png" },
    { "docs/other.md", "![a][b]\n\n[b]: assets/pic.png 'title'", "pic.png" },
    { "docs/other.md", "[b]:\n   assets/pic.png", "pic.png" },
    { "docs/other.md", "> [b]: <assets/my pic.png>", "my pic.png" },
    { "docs/other.md", '<img src="assets/pic.png">', "pic.png" },
    { "docs/other.md", '<img src="assets/a&amp;b.png">', "a&b.png" },
    { "docs/other.md", '<a href="assets/pic.png">x</a>', "pic.png" },
    { "docs/other.md", '<video poster="assets/pic.png">', "pic.png" },
    { "docs/page.mdx", '<Image src={"assets/pic.png"} />', "pic.png" },
    { "docs/other.md", "![[pic.png|300]]", "pic.png" },
    { "docs/other.md", "| ![[folder/my pic.png\\|300]] |", "my pic.png" },
    { "docs/other.md", "![[my%20pic.png]]", "my pic.png" },
    { "docs/other.md", "![[C#.png]]", "C#.png" },
    { ".github/README.md", "![](../docs/assets/pic.png)", "pic.png" },
    { "docs/other.md", "![](file://" .. root .. "/docs/assets/pic.png)", "pic.png" },
    -- a link that leads to no file here: the name decides
    { "docs/other.md", "![](~/notes/assets/pic.png)", "pic.png" },
    { "docs/other.md", "![]($IMAGES_NO_SUCH_VAR/docs/assets/pic.png)", "pic.png" },
    { "docs/other.md", "![](/static/img/assets/pic.png)", "pic.png" },
    { "docs/other.md", "![](Assets/PIC.png)", "pic.png" },
  }) do
    local doc = write(case[1], case[2] .. "\n")
    local list, reason = found()
    H.eq(reason, nil, case[2])
    H.falsy(vim.tbl_contains(vim.split(list, "|"), case[3]), case[3] .. " is linked in " .. case[1] .. " by " .. case[2])
    H.contains(list, "left.png", "...and left.png is not: " .. case[2])
    vim.uv.fs_unlink(doc)
  end

  -- a link to another file of the same name is no link to this one
  write("other/assets/pic.png")
  local same_name = write("other/doc.md", "![](assets/pic.png) ![](https://example.org/left.png)\n")
  H.contains((found()), "|pic.png", "another file of that name is linked, not this one")
  vim.uv.fs_unlink(same_name)

  -- an unwritten link in another document, and in the document itself
  local other = vim.fn.bufadd(root .. "/sub/unsaved.md")
  vim.fn.bufload(other)
  vim.api.nvim_buf_set_lines(other, 0, -1, false, { "![](../docs/assets/pic.png)" })
  H.falsy(found():find("|pic.png", 1, true), "linked in a document that is not written yet")
  vim.api.nvim_buf_delete(other, { force = true })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![](assets/pic.png)" })
  H.falsy(found():find("|pic.png", 1, true), "linked in the open document")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "nothing" })

  -- the open file counts whatever it is: the project's documents are Markdown and HTML
  local plain = vim.fn.bufadd(root .. "/docs/notes.txt")
  vim.fn.bufload(plain)
  vim.api.nvim_buf_set_lines(plain, 0, -1, false, { '<img srcset="assets/pic.png 2x">' })
  H.falsy(
    vim.iter(orphans.find(plain)):any(function(o)
      return o.rel == "pic.png"
    end),
    "linked in the open file"
  )
  vim.api.nvim_buf_delete(plain, { force = true })

  -- an image that a symbolic link shows is in use
  if vim.uv.fs_symlink(root .. "/docs/assets/pic.png", root .. "/other/shown.png") then -- Windows: with a privilege
    H.falsy(found():find("|pic.png", 1, true), "a symbolic link leads to the image")
    vim.uv.fs_unlink(root .. "/other/shown.png")
  end

  -- ── the folders a paste prefers to paste.dir (paste.existing_dir_names) ───
  write("docs/resources/res.png")
  write("docs/resources/used.png")
  write("docs/Ressourcen/zwei.png")
  write("docs/Pictures/no.png")
  local with_resources = write("docs/other.md", "![](resources/used.png)\n")
  local all = "|" .. found() .. "|"
  H.contains(all, "|resources/res.png|", "a Resources folder is searched, in any case")
  H.contains(all, "|Ressourcen/zwei.png|", "and every other one of that list")
  H.contains(all, "|assets/left.png|", "paste.dir as well")
  H.falsy(all:find("used.png", 1, true), "a linked image there is in use")
  H.falsy(all:find("no.png", 1, true), "another folder is not searched")
  local badges = index.scan_sync(root).orphans
  H.ok(badges[root .. "/docs/resources/res.png"], "the badges of the tree know the folder too")
  H.falsy(badges[root .. "/docs/resources/used.png"])
  H.falsy(badges[root .. "/docs/Pictures/no.png"])
  require("images.config").setup({ paste = { existing_dir_names = {} } })
  H.falsy(found():find("res.png", 1, true), "switched off with the option")
  require("images.config").setup(nil)
  vim.fn.delete(root .. "/docs/assets", "rf")
  H.eq((found()), "Ressourcen/zwei.png|resources/res.png", "also without paste.dir")
  for _, name in ipairs({ "pic.png", "left.png" }) do
    write("docs/assets/" .. name)
  end
  vim.uv.fs_unlink(with_resources)
  vim.fn.delete(root .. "/docs/resources", "rf")
  vim.fn.delete(root .. "/docs/Ressourcen", "rf")

  -- ── large documents: read to the end, in time, and in slices ──────────────
  local large = write("docs/large.html", ("x"):rep(3 * 1024 * 1024) .. '<img src="assets/pic.png">')
  local rest, too_large = found()
  H.eq(too_large, nil, "a document of 3 MiB is read")
  H.contains(rest, "left.png")
  H.falsy(rest:find("|pic.png", 1, true), "up to its last link")
  -- one line, as a minifier writes it: what made every search start over at each hit
  for _, filler in ipairs({ "](", "]: ", "[[", 'src="', "src=", "](x " }) do
    write("docs/large.html", filler:rep(20000 / #filler) .. '"><img src="assets/pic.png">')
    local started = vim.uv.hrtime()
    rest = found()
    H.contains(rest, "left.png")
    H.falsy(rest:find("|pic.png", 1, true), "behind many " .. filler)
    H.ok((vim.uv.hrtime() - started) / 1e9 < 1.5, "in time: " .. filler)
  end
  -- the scan of the tree hands the editor back inside of a document
  write("docs/large.html", ('<a href="x.html">![](y.png)</a>'):rep(2000))
  local slice, defer = index.SLICE_MS, vim.defer_fn
  local steps, scanned = 0, nil
  index.SLICE_MS = 0
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.defer_fn = function(fn, ms)
    steps = steps + 1
    return defer(fn, ms and 0)
  end
  index.scan(root, function(r)
    scanned = r
  end)
  local finished = vim.wait(20000, function()
    return scanned ~= nil
  end, 1)
  index.SLICE_MS, vim.defer_fn = slice, defer
  H.ok(finished, "the scan ends")
  H.ok(steps > 3500, "one document is many steps: " .. steps)
  vim.uv.fs_unlink(large)

  -- ── a project that was not read to the end has no orphans, only a reason ──
  ---@param label string
  ---@param expected string
  local function refuses(label, expected)
    local list, reason = found()
    H.eq(list, "", label .. ": nothing is offered")
    H.contains(reason or "", expected, label)
  end
  write("sub/deep.md", "nothing\n")
  local scandir, open, read = vim.uv.fs_scandir, vim.uv.fs_open, vim.uv.fs_read
  ---@diagnostic disable: duplicate-set-field
  vim.uv.fs_scandir = function(dir)
    if vim.endswith(dir, "/sub") then return nil, "EACCES", "EACCES" end
    return scandir(dir)
  end
  refuses("a folder elsewhere in the project", "folder not readable: " .. root .. "/sub")
  vim.uv.fs_scandir = scandir
  vim.uv.fs_open = function(path, ...)
    if vim.endswith(path, "/deep.md") then return nil, "EACCES", "EACCES" end
    return open(path, ...)
  end
  refuses("a document that cannot be opened", "document too large or not readable: " .. root .. "/sub/deep.md")
  vim.uv.fs_open = open
  vim.uv.fs_read = function(fd, size, at)
    return read(fd, math.max(0, size - 1), at)
  end
  refuses("a document that is read in part", "not readable")
  vim.uv.fs_read = read
  ---@diagnostic enable: duplicate-set-field
  local max = index.MAX_ENTRIES
  index.MAX_ENTRIES = 3
  refuses("a project that is too large", "more than 3 files")
  index.MAX_ENTRIES = max
  require("images.config").setup({ paste = { dir = "../../elsewhere" } })
  vim.fn.mkdir(vim.fs.dirname(root) .. "/elsewhere", "p")
  refuses("a paste folder outside the project", "folder not searched")
  vim.fn.delete(vim.fs.dirname(root) .. "/elsewhere", "d")
  require("images.config").setup(nil)

  -- ── the question before the delete is answered later: judged once more ────
  local dialog, kit_before = require("lib.nvim.ui.dialog"), package.loaded["ui.kit"]
  local yesno, answer = dialog.yesno, nil
  dialog.yesno = function(_, _, cb)
    answer = cb
  end
  package.loaded["ui.kit"] = {
    select = function(o)
      for _, item in ipairs(o.items) do
        if item.rel == "pic.png" then o.on_select(item) end
      end
    end,
  }
  vim.api.nvim_set_current_buf(buf)
  local ran, err = pcall(function()
    require("images").orphans()
    local late = write("sub/late.md", "![](../docs/assets/pic.png)\n")
    answer(true)
    H.ok(vim.uv.fs_stat(root .. "/docs/assets/pic.png"), "linked while the question was open: not deleted")
    vim.uv.fs_unlink(late)
    require("images").orphans()
    answer(true)
    H.eq(vim.uv.fs_stat(root .. "/docs/assets/pic.png"), nil, "still unused: deleted")
  end)
  dialog.yesno, package.loaded["ui.kit"] = yesno, kit_before
  H.ok(ran, tostring(err))

  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete(root, "rf")
end
