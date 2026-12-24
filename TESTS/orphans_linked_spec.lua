-- TESTS/orphans_linked_spec.lua — links in the file system: one to a folder that the walk does not read otherwise ends
-- the search, since a document behind it may link any image. One to a folder that is read changes nothing.

---@param H table harness from TESTS/harness.lua
return function(H)
  H.git_ignores()
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  base = index.norm(vim.uv.fs_realpath(base) or base)
  local root = base .. "/project"
  local function write(rel, text)
    H.write(base .. "/" .. rel, text)
    return base .. "/" .. rel
  end
  write("project/.git/config", "[core]\n")
  write("project/docs/doc.md", "nothing\n")
  write("project/docs/assets/pic.png", "x")
  write("project/common/note.md", "nothing\n")
  write("project/node_modules/tool/readme.md", "nothing\n")
  write("outside/note.md", "![](../project/docs/assets/pic.png)\n")

  ---A link to a folder; on Windows a junction, which needs no privilege.
  local function link(target, rel)
    assert(vim.uv.fs_symlink(target, root .. "/" .. rel, { dir = true, junction = true }))
    return root .. "/" .. rel
  end
  local function unlink(rel)
    -- Windows removes a junction as a folder
    if not vim.uv.fs_unlink(root .. "/" .. rel) then assert(vim.uv.fs_rmdir(root .. "/" .. rel)) end
  end
  ---@param from? string
  ---@return string list
  ---@return Images.OrphanIndex.Result result
  local function found(from)
    index.clear_cache(from or root)
    local result = index.scan_sync(from or root)
    local out = {}
    for path in pairs(result.orphans) do
      out[#out + 1] = vim.fs.basename(path)
    end
    table.sort(out)
    return table.concat(out, "|"), result
  end
  ---@param label string
  local function searched(label, from)
    local list, result = found(from)
    H.eq(result.reason, nil, label)
    H.eq(list, "pic.png", label)
  end
  ---@param path string
  ---@param target string
  local function refused(path, target, label)
    local list, result = found()
    H.eq(list, "", label)
    H.eq(result.partial, true, label)
    H.eq(result.linked, path, label)
    H.eq(result.reason, "linked folder not searched: " .. path .. " -> " .. target, label)
  end
  searched("fixture: nothing is linked")

  -- ── a target that is not searched ─────────────────────────────────────────
  local shared = link(base .. "/outside", "docs/shared")
  refused(shared, base .. "/outside", "out of the project")
  link(base .. "/outside", "docs/again")
  local _, both = found()
  H.contains(both.reason or "", " (and 1 more)", "several are counted")
  unlink("docs/again")
  unlink("docs/shared")

  write("project-common/note.md", "nothing\n")
  refused(link(base .. "/project-common", "two"), base .. "/project-common", "a neighbour whose name begins like the project")
  unlink("two")
  refused(link(base, "up"), base, "a folder above the project")
  unlink("up")
  refused(link(root .. "/node_modules/tool", "tool"), root .. "/node_modules/tool", "in a folder that is not entered")
  unlink("tool")
  refused(link(base .. "/outside", "docs/shown.png"), base .. "/outside", "named like an image")
  unlink("docs/shown.png")

  -- ── one that is searched anyway ───────────────────────────────────────────
  link(root .. "/common", "docs/common")
  searched("a folder of the project")
  -- the project itself reached by a link: the walk names its folders by that one
  local alias = base .. "/alias"
  assert(vim.uv.fs_symlink(root, alias, { dir = true, junction = true }))
  searched("the project opened by a link", alias)
  unlink("docs/common")

  -- ── links that are no matter ──────────────────────────────────────────────
  link(base .. "/outside", "node_modules/linked")
  searched("in a folder that is not entered")
  unlink("node_modules/linked")
  link(base .. "/outside", "dist")
  searched("with the name of a folder that is not entered")
  unlink("dist")
  link(root, "docs/top")
  link(root .. "/docs", "docs/self")
  searched("circles")
  unlink("docs/top")
  unlink("docs/self")
  link(base .. "/nowhere", "docs/lost")
  link(root .. "/docs/b", "docs/a")
  link(root .. "/docs/a", "docs/b")
  searched("to nowhere, and two that lead to each other")
  unlink("docs/lost")
  unlink("docs/a")
  unlink("docs/b")

  -- gone between the walk and the look at its target
  shared = link(root .. "/common", "docs/shared")
  local realpath = vim.uv.fs_realpath
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_realpath = function(path, ...)
    if path == shared then return nil, "ENOENT: gone", "ENOENT" end
    return realpath(path, ...)
  end
  local ok, list, result = pcall(found)
  vim.uv.fs_realpath = realpath
  H.ok(ok, tostring(list))
  H.eq(list, "", "a link that is gone during the search")
  H.eq(result.changed, shared, "the search starts over")
  unlink("docs/shared")

  -- ── what the user is told ─────────────────────────────────────────────────
  shared = link(base .. "/outside", "docs/shared")
  local reason = "linked folder not searched: " .. shared .. " -> " .. base .. "/outside"
  vim.api.nvim_set_current_buf(vim.fn.bufadd(root .. "/docs/doc.md"))
  local orphans, why = require("images.orphans").find(0)
  H.eq(#orphans, 0, ":Image orphans offers nothing")
  H.eq(why, reason, "and names the link")

  local tree = require("images.integrations.tree")
  local said = {}
  local notify, cwd = vim.notify, vim.fn.getcwd()
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.notify = function(message)
    said[#said + 1] = message
  end
  vim.uv.chdir(root)
  local told, failure = pcall(function()
    tree.rescan(true)
    H.ok(
      vim.wait(5000, function()
        return said[1] ~= nil
      end, 5),
      "the tree says why nothing is marked"
    )
  end)
  vim.notify = notify
  vim.uv.chdir(cwd)
  H.ok(told, tostring(failure))
  H.eq(said[1], "images.nvim: unused images are not marked, " .. reason)
  vim.cmd("bwipeout!")
  unlink("docs/shared")
  vim.fn.delete(alias)
  vim.fn.delete(base, "rf")
end
