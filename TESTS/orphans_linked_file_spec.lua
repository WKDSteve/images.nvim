-- TESTS/orphans_linked_file_spec.lua — a link to a file is read like the file: a document from the folder of the link and
-- from its own, a text, and a drawing, which may show another image.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  base = index.norm(vim.uv.fs_realpath(base) or base)
  local root = base .. "/project"
  H.write(root .. "/.git/config", "[core]\n")
  H.write(root .. "/docs/doc.md", "nothing\n")
  H.write(root .. "/docs/assets/pic.png", "x")
  H.write(root .. "/common/note.md", "nothing\n")
  H.write(base .. "/outside/probe", "x")
  -- where the same links lead from the other folder: another file, which is there
  H.write(base .. "/outside/assets/pic.png", "x")
  H.write(root .. "/project/docs/assets/pic.png", "x")
  if not vim.uv.fs_symlink(base .. "/outside/probe", base .. "/probe") then
    vim.fn.delete(base, "rf")
    print("n/a  no symbolic link to a file without a privilege")
    return
  end

  ---@param label string
  ---@param expected string
  local function finds(expected, label)
    index.clear_cache(root)
    local result = index.scan_sync(root)
    H.eq(result.reason, nil, label)
    local out = {}
    for path in pairs(result.orphans) do
      out[#out + 1] = vim.fs.basename(path)
    end
    H.eq(table.concat(out, "|"), expected, label)
  end
  finds("pic.png", "fixture: nothing is linked")

  for _, case in ipairs({
    { "a document, its links read from the folder of the link", "docs/x.md", "![](assets/pic.png)\n" },
    { "a document, its links read from its own folder", "common/x.md", "![](../project/docs/assets/pic.png)\n" },
    { "a text", "common/x.csv", "pic.png\n" },
    { "a text without an extension", "common/x", "pic.png\n" },
    { "a drawing that shows the image", "common/x.svg", '<svg><image href="pic.png"/></svg>\n' },
  }) do
    local label, rel, text = case[1], case[2], case[3]
    local file = base .. "/outside/" .. vim.fs.basename(rel)
    H.write(file, text)
    assert(vim.uv.fs_symlink(file, root .. "/" .. rel))
    finds("", label)
    H.write(file, "nothing\n")
    finds("pic.png", label .. ": and without the name in it")
    vim.uv.fs_unlink(root .. "/" .. rel)
  end
  vim.fn.delete(base, "rf")
end
