-- TESTS/orphan_tree_spec.lua -- unreferenced images of a project (`images.orphan_index`) and the badge a
-- tree view gets for them (`images.integrations.tree`, the decorator `orphan` at lib.nvim.tree.registry).
-- That a tree draws a registered badge is filetree.nvim's own spec; here: what is found, that the lookup
-- touches no file, and that nothing is scanned before a tree listens.

---@diagnostic disable: need-check-nil, duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  H.git_ignores()
  local index = require("images.orphan_index")
  local tree = require("images.integrations.tree")
  local registry = require("lib.nvim.tree.registry")
  require("images.config").setup(nil) -- default paste.dir = "assets"

  local root = vim.fn.tempname()
  vim.fn.mkdir(root, "p")
  root = index.norm(vim.uv.fs_realpath(root) or root)

  ---@param rel string
  ---@param text? string
  local function write(rel, text)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text or "x")
    fd:close()
    return path
  end

  ---@param set table<string, any>
  ---@return string  the keys relative to the root, sorted, one per line
  local function rels(set)
    local out = {}
    for path in pairs(set) do
      out[#out + 1] = path:sub(#root + 2)
    end
    table.sort(out)
    return table.concat(out, "\n")
  end

  -- ── fixture ───────────────────────────────────────────────────────────────
  write(
    "doc.md",
    table.concat({
      "# Doc",
      "![a](assets/a.png)",
      '<img src="assets/c%20d.png" alt="html, with an escaped space">',
      "![from the root](/assets/root.png) and ![web](https://example.org/assets/other.png)",
      '![titled](assets/t.png "a title")',
      "",
    }, "\r\n")
  )
  write("assets/a.png")
  write("assets/b.png") -- nobody links it: an orphan
  write("assets/c d.png")
  write("assets/root.png")
  write("assets/t.png")
  write("assets/e.png") -- linked from sub/note.md with ..
  write("assets/notes.txt") -- no image
  write("sub/note.md", "![up](../assets/e.png)\n[plain link](assets/g.png)\n![ref][pic]\n\n[pic]: assets/h.png 'a title'\n")
  write("sub/assets/h.png") -- linked through a reference definition
  write("sub/assets/w.png") -- embedded the Obsidian way, from another folder
  write("sub/assets/v.png")
  write("wiki/page.md", "![[w.png]] and [[sub/assets/v.png|with a path and an alias]]\n")
  write("sub/assets/f.png") -- an orphan in the paste folder of another document
  write("sub/assets/g.png")
  write("icons/logo.png") -- no paste folder: an image the code may load, never judged
  write(".git/assets/x.png") -- a dot folder is not entered
  write(".git/readme.md", "x")
  write("node_modules/pkg/readme.md", "x")
  write("node_modules/pkg/assets/y.png")

  -- ── what is found ─────────────────────────────────────────────────────────
  local result = index.scan_sync(root)
  H.eq(rels(result.orphans), "assets/b.png\nsub/assets/f.png", "the two images no document links")
  H.eq(result.partial, false)
  H.eq(result.docs, 3, "doc.md, sub/note.md and wiki/page.md; nothing below .git or node_modules")
  H.eq(result.images, 11, "the images in the two paste folders")
  H.eq(result.root, root)

  H.eq(table.concat(index.wiki_names_in_line("![[a.png]] [[d/b.png|x]] [[c.png#top]]"), " "), "a.png b.png c.png")
  H.eq(table.concat(index.targets_in_line("  [pic]: assets/h.png"), " "), "assets/h.png")
  H.ok(tree.too_wide(vim.uv.os_homedir()), "the home folder is no project")
  H.ok(tree.too_wide("C:\\") and tree.too_wide("/"), "nor is the top of a drive")
  H.falsy(tree.too_wide(root))

  -- paths
  H.eq(index.collapse("C:/a/b/../c/./d.png"), "C:/a/c/d.png")
  H.eq(index.collapse("/a/../../b"), "/b", "a .. above the top is dropped")
  H.eq(index.norm("c:\\a\\b\\"), "C:/a/b")
  H.eq(index.target_path("img/a.png", "/p/docs", "/p"), "/p/docs/img/a.png")
  H.eq(index.target_path("<img/a b.png>", "/p/docs", "/p"), "/p/docs/img/a b.png", "angle brackets")
  H.eq(index.target_path("a.png?raw=1#frag", "/p", "/p"), "/p/a.png", "query and fragment")
  H.eq(index.target_path("https://example.org/a.png", "/p", "/p"), nil, "remote")
  H.eq(index.target_path("data:image/png;base64,AAAA", "/p", "/p"), nil)
  H.eq(index.target_path("#section", "/p", "/p"), nil)
  H.eq(index.target_path("D:\\pics\\a.png", "/p", "/p"), "D:/pics/a.png", "an absolute Windows path")
  local path, from_root = index.target_path("/img/a.png", "/p/docs", "/p")
  H.eq(path, "/img/a.png")
  H.eq(from_root, "/p/img/a.png", "a leading slash is also read from the root")

  -- a link that displays an image never leaves it an orphan, however the name is written
  local odd = root .. "/odd"
  write("odd/doc.md", '[a]: <assets/a b.png> "a title"\n![](assets/C#.png)\n![](assets/50%25.png)\n[p]: assets/v1.2 (1).png\n')
  write("odd/assets/a b.png")
  write("odd/assets/C#.png")
  write("odd/assets/50%25.png")
  write("odd/assets/v1.2 (1).png")
  write("odd/assets/left.png")
  H.eq(rels(index.scan_sync(odd).orphans), "odd/assets/left.png", "brackets with a title, #, % and parentheses")
  vim.fn.delete(odd, "rf")

  -- raw HTML in a written document: every entry of a srcset, and a value on another line than its name
  local html = root .. "/html"
  write(
    "html/page.html",
    '<img src=\r\n  "assets/one.png"\r\n  srcset="assets/two.png 1x,\r\n    assets/three.png 2x">\r\n<img src="assets/\r\nfour.png">\r\n'
      .. '<img src="x.png>\r\n<img src="assets/five.png">\r\n' -- a forgotten quote hides nothing behind it
  )
  for _, name in ipairs({ "one", "two", "three", "four", "five", "left" }) do
    write("html/assets/" .. name .. ".png")
  end
  H.eq(rels(index.scan_sync(html).orphans), "html/assets/left.png", "srcset, and src over several lines")
  -- the same in a buffer with unsaved changes
  local html_buf = vim.fn.bufadd(html .. "/page.html")
  vim.fn.bufload(html_buf)
  vim.api.nvim_buf_set_lines(html_buf, 0, 0, false, { "<img src=", '  "assets/left.png">' })
  H.eq(rels(index.scan_sync(html).orphans), "", "typed over two lines and not written yet")
  vim.api.nvim_buf_delete(html_buf, { force = true })
  vim.fn.delete(html, "rf")

  -- a document that is a symbolic link: its links count, read from the link's folder and from its own
  local outside = vim.fn.tempname()
  vim.fn.mkdir(outside .. "/deep", "p")
  local fd = assert(io.open(outside .. "/deep/shared.md", "wb"))
  fd:write("![by the link](assets/b.png)\n![by the file](" .. root .. "/sub/assets/f.png)\n")
  fd:close()
  local linked = vim.uv.fs_symlink(outside .. "/deep/shared.md", root .. "/shared.md")
  if linked then -- Windows allows it only with a privilege
    vim.uv.fs_symlink(outside .. "/nowhere.md", root .. "/dangling.md")
    local with_link = index.scan_sync(root)
    H.eq(rels(with_link.orphans), "", "images a linked document links are used")
    H.eq(with_link.partial, false, "a link that leads nowhere does not stop the verdict")
    vim.uv.fs_unlink(root .. "/shared.md")
    vim.uv.fs_unlink(root .. "/dangling.md")

    -- the relative links of the file itself, which lies in a folder the walk does not enter
    write(".venv/note.md", "![up](../assets/b.png)\n")
    vim.fn.mkdir(root .. "/sub/links", "p")
    vim.uv.fs_symlink(root .. "/.venv/note.md", root .. "/sub/links/note.md")
    H.eq(rels(index.scan_sync(root).orphans), "sub/assets/f.png", "read from the folder of the file as well")
    vim.fn.delete(root .. "/sub/links", "rf")
    vim.fn.delete(root .. "/.venv", "rf")
  end
  vim.fn.delete(outside, "rf")

  -- a dot folder holds documents too, the ones of tools and version control do not
  write(".github/README.md", "![b](../assets/b.png)\n")
  write(".cache/copy.md", "![f](../sub/assets/f.png)\n")
  H.eq(rels(index.scan_sync(root).orphans), "sub/assets/f.png", "a document in .github links the image")
  vim.fn.delete(root .. "/.github", "rf")
  vim.fn.delete(root .. "/.cache", "rf")

  -- a folder that cannot be read may hold the document that links an image: no verdict then
  local real_scandir = vim.uv.fs_scandir
  local reason
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_scandir = function(dir)
    if vim.endswith(dir, "/wiki") then return nil, reason .. ": " .. dir, reason end
    return real_scandir(dir)
  end
  reason = "EACCES"
  local denied = index.scan_sync(root)
  reason = "ENOENT"
  local gone = index.scan_sync(root)
  vim.uv.fs_scandir = real_scandir
  H.eq(rels(denied.orphans), "", "an unreadable folder: no image is called unused")
  H.eq(denied.partial, true, "...and the scan says it is not complete")
  H.eq(denied.unreadable, root .. "/wiki", "...and names the folder")
  H.eq(gone.unreadable, nil)
  H.eq(gone.partial, true, "a folder that vanished during the walk may lie below one that was read by now")
  H.eq(rels(gone.orphans), "")
  H.eq(gone.changed, root .. "/wiki", "...which a scan in the background sees the next time")

  -- a link that is typed but not written yet counts: the image was pasted a moment ago
  local open = vim.fn.bufadd(root .. "/doc.md")
  vim.fn.bufload(open)
  vim.api.nvim_buf_set_lines(open, 0, 0, false, { "![new](assets/b.png)" })
  H.eq(rels(index.scan_sync(root).orphans), "sub/assets/f.png", "linked in a buffer with unsaved changes")
  vim.api.nvim_buf_delete(open, { force = true })

  -- a second scan reads no document again; a written one is read, and only that one
  H.eq(rels(index.scan_sync(root).orphans), "assets/b.png\nsub/assets/f.png", "fixture: b.png is looked up again")
  local read_before = index.stats.docs_read
  H.eq(rels(index.scan_sync(root).orphans), "assets/b.png\nsub/assets/f.png", "the same answer from the cache")
  H.eq(index.stats.docs_read, read_before, "an unchanged project costs no document read")
  write("wiki/page.md", "![[w.png]] and [[sub/assets/v.png|x]] and now ![[f.png]] as well\n")
  H.eq(rels(index.scan_sync(root).orphans), "assets/b.png", "a written document is read again")
  H.eq(index.stats.docs_read, read_before + 2, "... and only that one, for its links and for the names in it")
  write("wiki/page.md", "![[w.png]] and [[sub/assets/v.png|with a path and an alias]]\n")
  vim.uv.fs_unlink(root .. "/sub/note.md")
  H.eq(
    rels(index.scan_sync(root).orphans),
    "assets/b.png\nassets/e.png",
    "a deleted document takes its links along, cache or not (and sub/assets is no paste folder without it)"
  )
  write("sub/note.md", "![up](../assets/e.png)\n[plain link](assets/g.png)\n![ref][pic]\n\n[pic]: assets/h.png 'a title'\n")
  H.eq(rels(index.scan_sync(root).orphans), "assets/b.png\nsub/assets/f.png", "fixture: as before")

  -- a walk that was cut short names nothing: an unread link would make an image look unlinked
  local max_entries = index.MAX_ENTRIES
  index.MAX_ENTRIES = 3
  local cut = index.scan_sync(root)
  index.MAX_ENTRIES = max_entries
  H.eq(cut.partial, true)
  H.eq(rels(cut.orphans), "", "no orphan from a partial walk")

  -- so does a document too large to read
  local max_bytes = index.MAX_DOC_BYTES
  index.MAX_DOC_BYTES = 10
  local unread = index.scan_sync(root)
  index.MAX_DOC_BYTES = max_bytes
  H.eq(unread.partial, true)
  H.eq(rels(unread.orphans), "")

  -- ── in the background ─────────────────────────────────────────────────────
  local slice = index.SLICE_MS
  index.SLICE_MS = 0 -- every step its own slice: the scan must survive being interrupted everywhere
  local done
  index.scan(root, function(r)
    done = r
  end)
  H.eq(done, nil, "scan() returns before anything is read")
  H.ok(
    vim.wait(5000, function()
      return done ~= nil
    end, 5),
    "the background scan ends"
  )
  H.eq(rels(done.orphans), "assets/b.png\nsub/assets/f.png", "the same answer in slices")
  local late
  local cancel = index.scan(root, function(r)
    late = r
  end)
  cancel()
  vim.wait(200, function()
    return late ~= nil
  end, 5)
  H.eq(late, nil, "a cancelled scan reports nothing")
  index.SLICE_MS = slice

  -- ── the decorator ─────────────────────────────────────────────────────────
  local cwd = vim.fn.getcwd()
  vim.cmd.cd(root)
  H.ok(tree.register(), "registered")
  local decorator = registry.get("decorator", tree.NAME)
  H.ok(decorator, "the entry is at the registry")
  H.eq(decorator.key, "path")
  H.eq(decorator.roll_up, "count", "a folder shows how many lie below it")
  H.eq(decorator.slot, "badge")

  vim.wait(100, function()
    return tree.last_scan() ~= nil
  end, 5)
  H.eq(tree.last_scan(), nil, "nothing is scanned before a tree subscribes")
  H.eq(decorator.get(root .. "/assets/b.png"), nil)
  H.falsy(pcall(vim.api.nvim_get_autocmds, { group = "images.tree.orphans" }), "and no autocommand waits")

  local emitted = {}
  local unsubscribe = decorator.subscribe(function(keys)
    emitted[#emitted + 1] = keys or "all"
  end)
  H.eq(#emitted, 0, "subscribing returns before the scan")
  H.ok(
    vim.wait(5000, function()
      return #emitted > 0
    end, 5),
    "the scan of the working directory reports"
  )
  H.eq(table.concat(emitted[1], "\n"), root .. "/assets/b.png\n" .. root .. "/sub/assets/f.png", "the keys that changed")

  -- `get` and `all` while every way to the disk is closed
  local fs_stat, fs_scandir, fs_open, io_open = vim.uv.fs_stat, vim.uv.fs_scandir, vim.uv.fs_open, io.open
  local function closed()
    error("the lookup touched the disk")
  end
  vim.uv.fs_stat, vim.uv.fs_scandir, vim.uv.fs_open, io.open = closed, closed, closed, closed
  local looked, badge = pcall(decorator.get, root .. "/assets/b.png")
  local looked_miss, miss = pcall(decorator.get, root .. "/assets/a.png")
  local listed, all = pcall(decorator.all)
  vim.uv.fs_stat, vim.uv.fs_scandir, vim.uv.fs_open, io.open = fs_stat, fs_scandir, fs_open, io_open
  H.ok(looked and looked_miss and listed, "get and all are table lookups")
  H.eq(badge.text, "orphan")
  H.eq(badge.count, 1)
  H.eq(badge.status, "orphan")
  H.eq(miss, nil, "a referenced image has no badge")
  H.eq(rels(all), "assets/b.png\nsub/assets/f.png")
  H.eq(decorator.get(root .. "/icons/logo.png"), nil, "an image outside a paste folder is not judged")

  -- a document is written that links the orphan: the badge goes, a moment later, and only its key is named
  tree.DEBOUNCE_MS = 10
  emitted = {}
  write("doc.md", "![a](assets/a.png) ![b](assets/b.png) ![c](<assets/c d.png>) ![r](assets/root.png) ![t](assets/t.png)\n")
  vim.api.nvim_exec_autocmds("BufWritePost", { pattern = root .. "/doc.md" })
  vim.api.nvim_exec_autocmds("BufWritePost", { pattern = root .. "/doc.md" })
  H.ok(
    vim.wait(5000, function()
      return #emitted > 0
    end, 5),
    "a written document starts a scan"
  )
  H.eq(table.concat(emitted[1], "\n"), root .. "/assets/b.png")
  H.eq(decorator.get(root .. "/assets/b.png"), nil)
  H.ok(decorator.get(root .. "/sub/assets/f.png"), "the other orphan stays")
  vim.wait(100, function()
    return #emitted > 1
  end, 5)
  H.eq(#emitted, 1, "two writes close together are one scan")

  -- a file that can name no image starts nothing
  local scans = tree.last_scan()
  vim.api.nvim_exec_autocmds("BufWritePost", { pattern = root .. "/run.zip" })
  vim.wait(100, function()
    return tree.last_scan() ~= scans
  end, 5)
  H.ok(tree.last_scan() == scans, "an archive is no reason to scan")
  vim.api.nvim_exec_autocmds("BufWritePost", { pattern = root .. "/Makefile" })
  H.ok(
    vim.wait(5000, function()
      return tree.last_scan() ~= scans
    end, 5),
    "a file without an extension is: it can name an image"
  )

  -- a file operation of a tree: the orphan is deleted
  emitted = {}
  vim.uv.fs_unlink(root .. "/sub/assets/f.png")
  vim.api.nvim_exec_autocmds("User", { pattern = "FiletreeChanged" })
  H.ok(
    vim.wait(5000, function()
      return #emitted > 0
    end, 5),
    "a file operation starts a scan"
  )
  H.eq(rels(decorator.all()), "", "no orphan is left")

  -- the last tree leaves: nothing waits any more
  unsubscribe()
  H.falsy(pcall(vim.api.nvim_get_autocmds, { group = "images.tree.orphans" }), "the autocommands are gone")
  local before = tree.last_scan()
  tree.rescan()
  vim.wait(100, function()
    return tree.last_scan() ~= before
  end, 5)
  H.ok(tree.last_scan() == before, "rescan() without a listening tree scans nothing")

  -- ── the badge text, unregister, the option ────────────────────────────────
  write("assets/new.png")
  H.ok(tree.register({ badge = "unused" }))
  decorator = registry.get("decorator", tree.NAME)
  emitted = {}
  local unsubscribe2 = decorator.subscribe(function(keys)
    emitted[#emitted + 1] = keys or "all"
  end)
  vim.wait(5000, function()
    return #emitted > 0
  end, 5)
  H.eq(decorator.get(root .. "/assets/new.png").text, "unused", "a configured badge text")
  unsubscribe2()
  tree.unregister()
  H.eq(registry.get("decorator", tree.NAME), nil, "unregister takes the entry out")
  H.eq(tree.last_scan(), nil)

  local config = require("images.config")
  config.setup({ tree = false })
  H.eq(config.get().tree, false, "tree = false is a known option")
  H.eq(#config.issues(), 0, "and no issue: " .. table.concat(config.issues(), "; "))
  config.setup({ tree = { badge = "x" } })
  H.eq(config.get().tree.badge, "x")
  config.setup(nil)
  H.eq(config.get().tree, true, "on by default")

  -- ── the roots of the trees ────────────────────────────────────────────────
  -- A second project, which is not the working directory (that is still `root`, with the orphan
  -- assets/new.png from above).
  local other = vim.fn.tempname()
  vim.fn.mkdir(other .. "/assets", "p")
  other = index.norm(vim.uv.fs_realpath(other) or other)
  vim.fn.writefile({ "![a](assets/a.png)" }, other .. "/doc.md")
  vim.fn.writefile({ "x" }, other .. "/assets/a.png")
  vim.fn.writefile({ "x" }, other .. "/assets/lost.png")

  ---@param set table<string, any>
  ---@return string  the keys, sorted, one per line
  local function keys_of(set)
    local out = vim.tbl_keys(set)
    table.sort(out)
    return table.concat(out, "\n")
  end
  local function roots_changed()
    vim.api.nvim_exec_autocmds("User", { pattern = "FiletreeRoots", modeline = false })
  end

  H.ok(tree.register())
  decorator = registry.get("decorator", tree.NAME)
  local shown = { other }
  emitted = {}
  local unsubscribe3 = decorator.subscribe(function(keys)
    emitted[#emitted + 1] = keys or "all"
  end, {
    roots = function()
      return shown
    end,
  })
  H.ok(
    vim.wait(5000, function()
      return #emitted > 0
    end, 5),
    "the scan of the root of the tree reports"
  )
  H.eq(keys_of(decorator.all()), other .. "/assets/lost.png", "the root the tree shows is scanned, not the working directory")
  H.eq(tree.last_scan(root), nil, "the working directory was not walked")
  H.eq(table.concat(tree.roots(), "\n"), other)

  -- a second tree on another root: that one is scanned, the first is left alone
  local scan_other = tree.last_scan(other)
  shown = { other, root }
  roots_changed()
  H.ok(
    vim.wait(5000, function()
      return decorator.get(root .. "/assets/new.png") ~= nil
    end, 5),
    "a root that is new is scanned"
  )
  H.ok(tree.last_scan(other) == scan_other, "the root that stayed was not scanned again")
  H.ok(decorator.get(other .. "/assets/lost.png"), "and keeps its badge")

  -- `:cd` is nothing to a tree that says which roots it shows
  local scan_root = tree.last_scan(root)
  vim.api.nvim_exec_autocmds("DirChanged", { pattern = "global", modeline = false })
  vim.wait(100, function()
    return tree.last_scan(root) ~= scan_root
  end, 5)
  H.ok(tree.last_scan(root) == scan_root, "DirChanged scans nothing while every tree names its roots")

  -- the tree of the second project is given up: its badges go, and its scan is forgotten
  emitted = {}
  shown = { root }
  roots_changed()
  H.eq(table.concat(emitted[1] or {}, "\n"), other .. "/assets/lost.png", "the badge below a root no tree shows goes at once")
  H.eq(tree.last_scan(other), nil)

  -- two roots, one below the other: sub/ alone has no document that embeds w.png and v.png (wiki/page.md
  -- does, outside of it), so its scan names them; the scan of the project knows better, and wins
  shown = { root, root .. "/sub" }
  roots_changed()
  H.ok(
    vim.wait(5000, function()
      return tree.last_scan(root .. "/sub") ~= nil
    end, 5),
    "the root below is scanned"
  )
  H.ok(
    tree.last_scan(root .. "/sub").orphans[root .. "/sub/assets/w.png"],
    "fixture: on its own the folder calls the image unreferenced"
  )
  H.eq(decorator.get(root .. "/sub/assets/w.png"), nil, "an image the wider root knows a link to carries no badge")
  H.eq(keys_of(decorator.all()), root .. "/assets/new.png")
  shown = { root }
  roots_changed()

  -- a tree that hands no context stands for the working directory
  unsubscribe3()
  emitted = {}
  local unsubscribe4 = decorator.subscribe(function(keys)
    emitted[#emitted + 1] = keys or "all"
  end)
  local roots, by_cwd = tree.roots()
  H.eq(table.concat(roots, "\n"), root, "without a context: the working directory")
  H.eq(by_cwd, true)
  H.ok(vim.wait(5000, function()
    return decorator.get(root .. "/assets/new.png") ~= nil
  end, 5))
  unsubscribe4()

  -- ── the two actions ───────────────────────────────────────────────────────
  local delete = registry.get("action", tree.DELETE)
  local again = registry.get("action", tree.RESCAN)
  H.ok(delete and again, "both actions are at the registry")
  H.eq(delete.key, nil, "no key unless one is configured: the menu of the tree has them")
  H.eq(delete.mutates, true)
  H.eq(again.mutates, false)
  H.eq(table.concat(delete.needs, ","), "file")
  H.eq(table.concat(again.needs, ","), "dir")

  shown = { root }
  local unsubscribe5 = decorator.subscribe(function(keys)
    emitted[#emitted + 1] = keys or "all"
  end, {
    roots = function()
      return shown
    end,
  })
  H.ok(vim.wait(5000, function()
    return decorator.get(root .. "/assets/new.png") ~= nil
  end, 5))
  write("assets/second.png")
  write("assets/third.png")
  tree.rescan()
  H.ok(vim.wait(5000, function()
    return decorator.get(root .. "/assets/third.png") ~= nil
  end, 5))

  H.ok(delete.when({ path = root .. "/assets/new.png" }), "delete applies to an image with the badge")
  H.falsy(delete.when({ path = root .. "/assets/a.png" }), "not to a linked one")
  H.falsy(delete.when({ path = root .. "/doc.md" }), "nor to a document")
  H.falsy(delete.when({}), "nor to a node without a path")

  -- no tree with a trash here: one question of its own, and "no" moves nothing. The trash of the system is a double.
  local sent = {}
  local bin = root .. "/node_modules/" -- a folder that is not searched
  ---@type fun(path: string, cb: fun(ok: boolean, err?: string))
  local send = function(image, cb)
    cb(vim.uv.fs_rename(image, bin .. vim.fs.basename(image)) == true)
  end
  local trash_before = package.loaded["lib.nvim.fs.trash"]
  local bin_before = package.loaded["lib.nvim.fs.trash.recycle_bin"]
  package.loaded["lib.nvim.fs.trash.recycle_bin"] = {} -- the double loses nothing, on Windows neither
  package.loaded["lib.nvim.fs.trash"] = {
    trash = function(image, cb)
      sent[#sent + 1] = image
      send(image, cb)
    end,
  }
  local dialog = require("lib.nvim.ui.dialog")
  local yesno, notify = dialog.yesno, vim.notify
  local asked, said = {}, {}
  local answer = false
  local unprompted
  ---@diagnostic disable-next-line: duplicate-set-field
  dialog.yesno = function(question, _, cb, opts)
    asked[#asked + 1] = question
    unprompted = opts and opts.unprompted
    cb(answer)
  end
  vim.notify = function(message, level)
    said[#said + 1] = { message = message, level = level }
  end
  delete.run({ { path = root .. "/assets/new.png" } })
  H.searched()
  H.eq(#asked, 1, "it asks")
  H.contains(asked[1], "to the trash")
  H.eq(unprompted, true, "the letters of its buttons wait a moment")
  H.contains(asked[1], "new.png")
  H.ok(vim.uv.fs_stat(root .. "/assets/new.png"), "cancel: the image stays")
  H.ok(decorator.get(root .. "/assets/new.png"), "and its badge")

  -- yes: the file goes, the badge goes with it, and no scan was needed for that
  answer = true
  emitted = {}
  local scan_before = tree.last_scan(root)
  local changed_fired = 0
  local changed_id = vim.api.nvim_create_autocmd("User", {
    pattern = "FileopsChanged",
    callback = function()
      changed_fired = changed_fired + 1
    end,
  })
  delete.run({ { path = root .. "/assets/new.png" }, { path = root .. "/assets/a.png" }, { path = root .. "/doc.md" } })
  H.searched()
  H.ok(
    vim.wait(5000, function()
      return changed_fired > 0
    end, 1),
    "the trash is through"
  )
  H.eq(vim.uv.fs_stat(root .. "/assets/new.png"), nil, "the unreferenced image is gone")
  H.ok(vim.uv.fs_stat(bin .. "new.png"), "to the trash")
  H.ok(vim.uv.fs_stat(root .. "/assets/a.png"), "a linked image in the selection is left alone")
  H.ok(vim.uv.fs_stat(root .. "/doc.md"), "and so is a document")
  H.eq(decorator.get(root .. "/assets/new.png"), nil, "the badge is gone at once")
  H.eq(table.concat(emitted[1], "\n"), root .. "/assets/new.png", "only its key is named")
  H.ok(tree.last_scan(root) == scan_before, "without a scan of the project")
  H.eq(changed_fired, 1, "a tree is told that a file went")
  vim.api.nvim_del_autocmd(changed_id)
  -- that event starts a scan a moment later: let it end before the next case
  vim.wait(5000, function()
    return tree.last_scan(root) ~= scan_before
  end, 5)

  -- an image that was linked since the last scan is judged again right before, and stays
  asked, said = {}, {}
  write("late.md", "![s](assets/second.png)\n")
  H.ok(decorator.get(root .. "/assets/second.png"), "fixture: the table still calls it unreferenced")
  delete.run({ { path = root .. "/assets/second.png" } })
  H.searched()
  H.eq(#asked, 0, "nothing is asked")
  H.ok(vim.uv.fs_stat(root .. "/assets/second.png"), "an image a document links by now is not deleted")
  H.eq(#said, 1)
  H.contains(said[1].message, "linked by now")
  H.eq(said[1].level, vim.log.levels.WARN)
  H.ok(
    vim.wait(5000, function()
      return decorator.get(root .. "/assets/second.png") == nil
    end, 5),
    "and the table is brought up to date"
  )

  -- the same while the question is open
  asked, said = {}, {}
  local late_doc
  ---@diagnostic disable-next-line: duplicate-set-field
  dialog.yesno = function(question, _, cb)
    asked[#asked + 1] = question
    late_doc = write("later.md", "![t](assets/third.png)\n")
    cb(true)
  end
  delete.run({ { path = root .. "/assets/third.png" } })
  H.searched()
  ---@diagnostic disable-next-line: duplicate-set-field
  dialog.yesno = function(question, _, cb)
    asked[#asked + 1] = question
    cb(answer)
  end
  H.eq(#asked, 1, "it asked")
  H.ok(vim.uv.fs_stat(root .. "/assets/third.png"), "linked while the question was open: not deleted")
  H.contains((said[1] or {}).message or "", "linked by now")
  H.eq(table.concat(sent, "|"), root .. "/assets/new.png", "the trash was handed nothing else")
  vim.uv.fs_unlink(late_doc)
  tree.rescan()
  H.ok(
    vim.wait(5000, function()
      return decorator.get(root .. "/assets/third.png") ~= nil
    end, 5),
    "fixture: unreferenced again"
  )

  -- several: the trash takes the first, fails for the second, and the third is linked while it is at work
  for _, name in ipairs({ "m1", "m2", "m3", "m4" }) do
    write("assets/" .. name .. ".png")
  end
  tree.rescan()
  H.ok(vim.wait(5000, function()
    return decorator.get(root .. "/assets/m4.png") ~= nil
  end, 5))
  asked, said, sent, answer = {}, {}, {}, true
  local works, judged_ms = send, tree.JUDGED_MS
  tree.JUDGED_MS = -1 -- every image is judged anew, as after a slow trash
  send = function(image, cb)
    if vim.fs.basename(image) == "m2.png" then -- not in the path: the temp folder has a random name
      write("meanwhile.md", "![](assets/m3.png)\n")
      return cb(false, "no such device")
    end
    if vim.fs.basename(image) == "m1.png" then write("assets/m4.png", "written anew") end
    works(image, cb)
  end
  delete.run(vim.tbl_map(function(name)
    return { path = root .. "/assets/" .. name .. ".png" }
  end, { "m1", "m2", "m3", "m4" }))
  H.ok(
    vim.wait(5000, function()
      return #said == 3
    end, 5),
    "each is said once: " .. vim.inspect(said)
  )
  tree.JUDGED_MS, send = judged_ms, works
  H.eq(#asked, 1, "one question for all")
  H.eq(table.concat(vim.tbl_map(vim.fs.basename, sent), "|"), "m1.png|m2.png", "the others are not handed over")
  H.contains(said[1].message, "1 image is linked by now")
  H.contains(
    said[2].message,
    "not moved to the trash: m2.png (no such device), left where it is; `:Image! orphans` deletes for good"
  )
  H.contains(
    said[3].message,
    "not moved to the trash: m4.png (it has changed since it was looked at), left where it is; `:Image orphans` looks again"
  )
  H.eq(vim.uv.fs_stat(root .. "/assets/m1.png"), nil)
  for _, name in ipairs({ "m2", "m3", "m4" }) do
    H.ok(vim.uv.fs_stat(root .. "/assets/" .. name .. ".png"), name .. " stays")
    vim.uv.fs_unlink(root .. "/assets/" .. name .. ".png")
  end
  vim.uv.fs_unlink(root .. "/meanwhile.md")
  -- without a sure trash: nothing is asked; and one that the trash of lib.nvim kept under another name
  write("assets/m5.png")
  tree.rescan()
  H.ok(vim.wait(5000, function()
    return decorator.get(root .. "/assets/m5.png") ~= nil
  end, 5))
  asked, said, sent = {}, {}, {}
  local orphans = require("images.orphans")
  local without_trash = orphans.without_trash
  ---@diagnostic disable-next-line: duplicate-set-field
  orphans.without_trash = function()
    return "no bin"
  end
  delete.run({ { path = root .. "/assets/m5.png" } })
  H.searched()
  orphans.without_trash = without_trash
  H.eq(#asked, 0, "no question about a trash that is not there")
  H.contains((said[1] or {}).message or "", "no trash for m5.png (no bin), left where it is; `:Image! orphans` deletes for good")
  asked, said = {}, {}
  local kept = root .. "/assets/m5.png.keep-1-2"
  send = function(image, cb)
    vim.uv.fs_rename(image, kept)
    cb(false, "nobody can tell", { ok = false, path = kept })
  end
  delete.run({ { path = root .. "/assets/m5.png" } })
  H.ok(vim.wait(5000, function()
    return #said == 1
  end, 5))
  send = works
  H.contains(said[1].message, "not moved to the trash: m5.png (nobody can tell), it lies at " .. kept .. " now")
  H.falsy(said[1].message:find("left where", 1, true))
  H.eq(decorator.get(root .. "/assets/m5.png"), nil, "the tree is told that it is not there any more")
  vim.uv.fs_unlink(kept)
  package.loaded["lib.nvim.fs.trash"], package.loaded["lib.nvim.fs.trash.recycle_bin"] = trash_before, bin_before
  tree.rescan()
  H.ok(vim.wait(5000, function()
    return decorator.get(root .. "/assets/m4.png") == nil
  end, 5))

  -- the tree shows a folder of the project: a document above it links the image
  local project = index.norm(vim.uv.fs_realpath(vim.fn.tempname():match("^(.*)[/\\]")) or "") .. "/project"
  vim.fn.mkdir(project .. "/.git", "p")
  vim.fn.mkdir(project .. "/docs/assets", "p")
  H.write(project .. "/README.md", "![](docs/assets/top.png)")
  H.write(project .. "/docs/doc.md", "x")
  H.write(project .. "/docs/assets/top.png", "x")
  shown = { root, project .. "/docs" }
  roots_changed()
  local top = project .. "/docs/assets/top.png"
  H.ok(
    vim.wait(5000, function()
      return decorator.get(top) ~= nil
    end, 5),
    "fixture: nothing below the shown folder links it"
  )
  asked = {}
  delete.run({ { path = top } })
  H.searched()
  H.eq(#asked, 0, "a document above the shown folder links it: nothing is asked")
  H.ok(vim.uv.fs_stat(top), "and nothing deleted")
  shown = { root }
  roots_changed()
  vim.fn.delete(project, "rf")

  -- with a tree that has a trash: the tree asks and deletes, images.nvim asks nothing
  asked, said = {}, {}
  local handed, typed_left = {}, nil
  local trash_ok = false
  local third = root .. "/assets/third.png"
  local restore_filetree = package.loaded["filetree"]
  package.loaded["filetree"] = {
    feature = function(name)
      if name ~= "trash" then return nil end
      return {
        available = function()
          return true
        end,
        -- what the delete key of the tree does: it asks, trashes, and says that files changed
        delete_current = function(opts)
          typed_left = vim.fn.getchar(1)
          handed[#handed + 1] = table.concat(opts.paths, ",")
          if not trash_ok then return end
          for _, image in ipairs(opts.paths) do
            vim.uv.fs_unlink(image)
          end
          vim.api.nvim_exec_autocmds("User", { pattern = "FiletreeChanged", modeline = false })
        end,
      }
    end,
  }
  vim.api.nvim_feedkeys(vim.keycode("l<CR>"), "nt", false) -- typed while the image was judged
  delete.run({ { path = third }, { path = root .. "/assets/a.png" } })
  H.searched()
  H.eq(typed_left, 0, "and cannot answer the question of the tree")
  H.eq(table.concat(handed, "\n"), third, "the trash of the tree is handed the unreferenced image, and only that")
  H.eq(#asked, 0, "the tree asks in its own words")
  H.ok(decorator.get(third), "a delete the tree did not do (the person said no) keeps the badge")
  trash_ok = true
  emitted = {}
  local scan_then = tree.last_scan(root)
  delete.run({ { path = third } })
  H.searched()
  H.eq(vim.uv.fs_stat(third), nil, "fixture: the tree trashed it")
  H.eq(decorator.get(third), nil, "the badge goes when the tree says that files changed")
  H.eq(table.concat(emitted[1], "\n"), third, "only its key is named")
  H.ok(tree.last_scan(root) == scan_then, "before any scan of the project")
  package.loaded["filetree"] = restore_filetree
  -- that event starts a scan a moment later: let it end before the next case
  vim.wait(5000, function()
    return tree.last_scan(root) ~= scan_then
  end, 5)

  -- "look again" on a folder: a scan, and one line that says what there is
  said = {}
  write("assets/fourth.png")
  again.run({ { path = root .. "/assets" } })
  H.ok(
    vim.wait(5000, function()
      return #said > 0
    end, 5),
    "the action reports when the scan is through"
  )
  H.contains(said[1].message, "1 unreferenced image")
  H.ok(decorator.get(root .. "/assets/fourth.png"), "and the new one has its badge")

  -- a folder that cannot be read: nothing is marked, and one line says why, however many images there are
  local readable_scandir = vim.uv.fs_scandir
  local locked = true
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_scandir = function(dir)
    if locked and vim.endswith(dir, "/wiki") then return nil, "EACCES: " .. dir, "EACCES" end
    return readable_scandir(dir)
  end
  -- waits for the scan of every root shown, started by `go`
  local function through(go)
    local olds = {}
    for _, r in ipairs(shown) do
      olds[r] = tree.last_scan(r) or false
    end
    go()
    H.ok(
      vim.wait(5000, function()
        for _, r in ipairs(shown) do
          if (tree.last_scan(r) or false) == olds[r] then return false end
        end
        return true
      end, 5),
      "fixture: the scans are through"
    )
  end
  local not_readable = root .. "/wiki"
  write("assets/fifth.png")
  said = {}
  through(tree.rescan)
  H.eq(keys_of(decorator.all()), "", "nothing counts as unused")
  H.eq(#said, 1, "one message for the search, not one per image")
  H.contains((said[1] or {}).message or "", "not readable: " .. not_readable)
  H.eq((said[1] or {}).level, vim.log.levels.WARN)
  through(tree.rescan)
  H.eq(#said, 1, "the scan after the next written document does not repeat it")
  said = {}
  through(function()
    again.run({ { path = root } })
  end)
  H.eq(#said, 1, "asked for, the search says it again")
  H.contains((said[1] or {}).message or "", "not readable", "...instead of 'no unreferenced image'")
  locked = false
  through(tree.rescan)
  H.ok(decorator.get(root .. "/assets/fifth.png"), "readable again: the badges are back")
  locked, said = true, {}
  through(tree.rescan)
  H.eq(#said, 1, "a folder that is locked once more is named once more")
  vim.uv.fs_scandir = readable_scandir

  unsubscribe5()
  said = {}
  again.run({})
  H.contains(said[1].message, "no tree shows the badges")
  dialog.yesno, vim.notify = yesno, notify

  -- keys, and no actions at all
  H.ok(tree.register({ keys = { delete = "gD" } }))
  H.eq(registry.get("action", tree.DELETE).key, "gD", "a configured key")
  H.eq(registry.get("action", tree.RESCAN).key, nil)
  H.ok(tree.register({ actions = false }))
  H.eq(registry.get("action", tree.DELETE), nil, "actions = false: only the badge")
  H.ok(registry.get("decorator", tree.NAME))
  tree.unregister()
  H.eq(registry.get("action", tree.RESCAN), nil, "unregister takes the actions out")
  config.setup({ tree = { actions = false, keys = { delete = "gD", rescan = { "gR" } } } })
  H.eq(#config.issues(), 0, "the options are known: " .. table.concat(config.issues(), "; "))
  config.setup(nil)

  tree.DEBOUNCE_MS = 400
  vim.cmd.cd(cwd)
  vim.fn.delete(root, "rf")
  vim.fn.delete(other, "rf")
end
