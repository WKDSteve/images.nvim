-- TESTS/orphans_linked_docs_spec.lua — a document that is reached through a linked folder of the project: a link in it
-- that goes up may start from the folder of the link as well. No link is followed, each document is read once.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local top = index.norm(vim.uv.fs_realpath(base) or base)
  local count = 0
  local root ---@type string

  ---A project of its own for each case: nothing of the one before is left.
  local function project()
    count = count + 1
    root = top .. "/" .. count
    vim.fn.mkdir(root, "p")
  end
  local function write(rel, text)
    H.write(root .. "/" .. rel, text or "x")
    return root .. "/" .. rel
  end
  ---A link to a folder; on Windows a junction, which needs no privilege.
  local function link(rel, target)
    vim.fn.mkdir(vim.fs.dirname(root .. "/" .. rel), "p")
    assert(vim.uv.fs_symlink(root .. (target == "" and "" or "/" .. target), root .. "/" .. rel, { dir = true, junction = true }))
  end
  ---@return string list
  ---@return Images.OrphanIndex.Result result
  local function found()
    index.clear_cache(root)
    local result = index.scan_sync(root)
    local out = {}
    for path in pairs(result.orphans) do
      out[#out + 1] = path:sub(#root + 2)
    end
    table.sort(out)
    return table.concat(out, "|"), result
  end
  ---@param expected string
  ---@param label string
  local function finds(expected, label)
    local list, result = found()
    H.eq(result.reason, nil, label)
    H.eq(list, expected, label)
  end

  -- `docs/assets/pic.png` is judged. `assets/pic.png`, of the same name, is where the link leads without the linked
  -- folder: it is there, so the name alone does not count.
  local function images()
    write("docs/doc.md", "nothing\n")
    write("docs/assets/pic.png")
    write("assets/pic.png")
  end

  project()
  images()
  write("common/note.md", "![](../assets/pic.png)\n")
  finds("docs/assets/pic.png", "fixture: without a linked folder the link means the other file")
  link("docs/common", "common")
  finds("", "read from the folder of the link as well")
  write("common/note.md", "![](../assets/other.png)\n")
  finds("docs/assets/pic.png", "only what it links")
  write("common/note.md", "![](../common/../assets/pic.png)\n")
  finds("", "a way down and up again on the way")
  vim.env.IMAGES_LINKED_DOCS = "pic"
  for _, text in ipairs({
    "![](%2e%2e/assets/pic.png)",
    "[![x](<../assets/pic.png> 'title')](../doc.md)",
    "[a](../assets/pic.png#top) [b](../doc.md)",
    "> - [pic]: ../assets/pic.png",
    "![](..\\assets\\pic.png)",
    "<img alt=x src=../assets/pic.png>",
    "<img srcset='../a.png 1x, ../assets/pic.png 2x'>",
    "<a\nhref =\n'../assets/pic.png'>",
    "<img src='&#46;&#46;/assets/pic.png'>",
    '<video poster="../assets/pic.png"></video><object data="../assets/pic.png">',
    'import pic from "../assets/pic.png"',
    "![](../assets/$IMAGES_LINKED_DOCS.png)",
    "const p = require('../assets/pic.png')",
    "<p style='background: url(../assets/pic.png)'>",
  }) do
    write("common/note.md", text .. "\n")
    finds("", text)
  end
  vim.env.IMAGES_LINKED_DOCS = nil
  write("common/note.md", "{{< include ../node_modules/part.inc >}}\n")
  write("docs/node_modules/part.inc", "pic.png\n")
  finds("", "a file that it takes in")

  -- a buffer that is not written yet
  write("common/note.md", "nothing\n")
  local buf = vim.fn.bufadd(root .. "/common/note.md")
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![](../assets/pic.png)" })
  finds("", "in a buffer")
  vim.api.nvim_buf_delete(buf, { force = true })

  -- a target that can be read in two ways
  write("common/note.md", "![](../assets/C#.png)\n")
  write("docs/assets/C#.png")
  write("assets/C#.png")
  finds("docs/assets/pic.png", "a name with a mark that also ends a target")

  -- a text that has the name of the file behind a link
  project()
  images()
  write("docs/a/keep.md", "nothing\n")
  write("one/assets/pic.png")
  link("one/a", "docs/a")
  local text = { text = "![](../assets/pic.png)\n", dir = root .. "/one/a", ext = "md" }
  H.eq(vim.tbl_count(index.scan_sync(root, { texts = { text } }).orphans), 0, "read from its own folder as well")

  project()
  images()
  write("common/deep/note.md", "![](../../assets/pic.png)\n")
  link("docs/common", "common")
  finds("", "from a folder below the linked one")

  project()
  images()
  write("a/note.md", "![](../assets/pic.png)\n")
  link("one/a", "a")
  link("docs/a", "a")
  write("one/assets/pic.png")
  finds("", "two links to one folder")

  -- docs/x -> b, b/y -> c/d: the document is also docs/x/y/note.md
  project()
  images()
  write("b/keep.md", "nothing\n")
  write("c/d/note.md", "![](../../assets/pic.png)\n")
  link("docs/x", "b")
  link("b/y", "c/d")
  finds("", "a link behind a link")

  -- docs/top -> the project: note.md is also docs/top/note.md
  project()
  images()
  H.write(top .. "/assets/pic.png", "x")
  write("note.md", "![](../assets/pic.png)\n")
  finds("assets/pic.png|docs/assets/pic.png", "fixture: a link that leads out of the project")
  link("docs/top", "")
  finds("assets/pic.png", "a link to a folder above, which is a circle: the other image is still not linked")

  project()
  images()
  write("docs/a/keep.md", "nothing\n")
  write("docs/b/note.md", ("![](%sassets/pic.png)\n"):format(("../"):rep(200)))
  link("docs/a/b", "docs/b")
  link("docs/b/a", "docs/a")
  local started = vim.uv.hrtime()
  found()
  H.ok((vim.uv.hrtime() - started) / 1e9 < 5, "two folders that link each other end")

  -- each document is read once for its links and once for the names, whatever leads to it
  project()
  images()
  write("common/note.md", "![](../assets/pic.png)\n")
  local before = index.stats.docs_read
  found()
  local plain = index.stats.docs_read - before
  link("docs/common", "common")
  link("docs/again", "common")
  before = index.stats.docs_read
  local _, result = found()
  H.ok(index.stats.docs_read - before <= plain, "a linked folder reads nothing again")
  H.eq(result.docs, 2, "documents")

  -- too many ways
  local max = index.MAX_READINGS
  index.MAX_READINGS = 3
  project()
  images()
  write("common/note.md", "![](../assets/pic.png)\n")
  for i = 1, 4 do
    write(("n%d/assets/pic.png"):format(i))
    link(("n%d/common"):format(i), "common")
  end
  local list
  list, result = found()
  H.eq(list, "", "more folders to start from than the limit")
  H.eq(result.partial, true)
  H.eq(result.reason, "too many linked folders lead to a document: " .. root .. "/common")
  index.MAX_READINGS = max
  list, result = found()
  H.eq(result.reason, nil, "within the limit")
  H.eq(list, "docs/assets/pic.png", "which none of them leads to")

  vim.fn.delete(base, "rf")
end
