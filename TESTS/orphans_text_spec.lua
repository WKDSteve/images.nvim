-- TESTS/orphans_text_spec.lua — files whose text is searched for the name of an image: one hit keeps it.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  local orphans = require("images.orphans")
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
  local config = '[remote "origin"]\n\turl = git@github.com:someone/my-site.git\n'
  write(".git/config", config)
  write("docs/doc.md", "nothing\n")
  for _, name in ipairs({ "pic.png", "My Pic.png", "a_b.png", "Öl Bild.png", "Größe.png", "left.png" }) do
    write("docs/assets/" .. name)
  end

  ---@return string list
  ---@return Images.OrphanIndex.Result result
  local function found()
    local result = index.scan_sync(root)
    local out = {}
    for path in pairs(result.orphans) do
      out[#out + 1] = vim.fs.basename(path)
    end
    table.sort(out)
    return table.concat(out, "|"), result
  end
  local all = "Größe.png|My Pic.png|a_b.png|left.png|pic.png|Öl Bild.png"
  H.eq((found()), all, "fixture: nothing is linked")

  local raw = "https://raw.githubusercontent.com/someone/"
  for _, case in ipairs({
    { "style.css", "a { background: url(../docs/assets/pic.png) }", "pic.png" },
    { "style.scss", "$x: 'PIC.PNG';", "pic.png" },
    { "guide.rst", ".. image:: docs/assets/My Pic.png", "My Pic.png" },
    { "guide.adoc", "image::my%20pic.png[]", "My Pic.png" },
    { "guide.adoc", "image::Gr%C3%B6%C3%9Fe.png[]", "Größe.png" },
    { "guide.adoc", "image::öl%20Bild.png[]", "Öl Bild.png" },
    { "guide.rst", "GRÖßE.PNG", "Größe.png" },
    { "paper.tex", "\\includegraphics[width=5cm]{docs/assets/pic}", "pic.png" },
    { "paper.tex", "\\includegraphics{assets/a\\_b.png}", "a_b.png" },
    { "notes.ipynb", '{"source": ["![](docs/assets/pic.png)"]}', "pic.png" },
    { "front.md", "---\ncover: docs/assets/pic.png\n---\ntext", "pic.png" },
    { "front.md", "+++\r\ncover = 'pic.png'\r\n+++\r\ntext", "pic.png" },
    { "own.md", "![](" .. raw .. "my-site/main/docs/assets/pic.png)", "pic.png" },
    { "own.md", "![](" .. raw .. "My-Site/main/docs/assets/My%20Pic.png?raw=1)", "My Pic.png" },
    { "own.md", "![](https://github.com/someone/my-site/blob/main/docs/assets/pic.png?raw=true)", "pic.png" },
    { "inline.html", "<div style=\"background: url('docs/assets/pic.png')\">", "pic.png" },
    { ".github/style.css", "pic.png", "pic.png" },
  }) do
    local path = write(case[1], case[2] .. "\n")
    local list = found()
    H.falsy(vim.tbl_contains(vim.split(list, "|"), case[3]), case[3] .. " is named in " .. case[1] .. ": " .. case[2])
    H.contains(list, "left.png", "...and left.png is not: " .. case[2])
    vim.uv.fs_unlink(path)
  end

  -- what does not name one
  for _, case in ipairs({
    { "guide.rst", "docs/assets/pic", "without the extension: only TeX does that" },
    { "text.md", "pic.png in the text of a document is no link", "prose" },
    { "own.md", "![](" .. raw .. "other/main/pic.png)", "another repository" },
    { "own.md", "![](https://example.org/pic.png)", "another web address" },
  }) do
    local path = write(case[1], case[2] .. "\n")
    H.eq((found()), all, case[3])
    vim.uv.fs_unlink(path)
  end

  -- a variable in the file name: the link displays that file while there is none of the literal name
  vim.env.IMAGES_SPEC_ORPHAN = "pic"
  local variable = write("docs/variable.md", "![](assets/$IMAGES_SPEC_ORPHAN.png)\n")
  local with_variable = found()
  vim.env.IMAGES_SPEC_ORPHAN = nil
  H.falsy(with_variable:find("|pic.png", 1, true), "displayed by a variable")
  H.contains(with_variable, "left.png")
  vim.uv.fs_unlink(variable)

  -- a repository that does not say what it is called: any may be meant
  local foreign = write("own.md", "![](" .. raw .. "other/main/pic.png)\n")
  write(".git/config", "[core]\n")
  H.falsy(found():find("|pic.png", 1, true), "no remote is known")
  write(".git/config", config)
  H.contains((found()), "|pic.png", "fixture: known again")
  vim.uv.fs_unlink(foreign)

  -- a file that is open with changes, and one the search starts from
  local css = write("style.css", "a {}\n")
  local buf = vim.fn.bufadd(css)
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a { background: url(pic.png) }" })
  H.falsy(found():find("|pic.png", 1, true), "named in a style sheet that is not written yet")
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.uv.fs_unlink(css)
  local tex = write("docs/open.tex", "x\n")
  buf = vim.fn.bufadd(tex)
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "\\includegraphics{pic}" })
  vim.bo[buf].modified = false -- only the text the command hands over is left to tell
  local offered = vim.tbl_map(function(o)
    return o.rel
  end, (orphans.find(buf)))
  H.falsy(vim.tbl_contains(offered, "pic.png"), "named in the open TeX document")
  H.ok(vim.tbl_contains(offered, "left.png"), "and left.png is not")
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.uv.fs_unlink(tex)

  -- a name across the border of two steps of the search, and in a file of one line
  local filler = 256 * 1024
  for _, before in ipairs({ filler - 3, filler, 3 * filler - 6 }) do
    local long = write("long.css", ("x"):rep(before) .. "pic.png" .. ("x"):rep(100))
    H.falsy(found():find("|pic.png", 1, true), "after " .. before .. " bytes")
    vim.uv.fs_unlink(long)
  end
  local many = write("many.ipynb", ("a.png "):rep(50000) .. "pic.png")
  local started = vim.uv.hrtime()
  H.falsy(found():find("|pic.png", 1, true), "behind many other names")
  H.ok((vim.uv.hrtime() - started) / 1e9 < 5, "in time")
  vim.uv.fs_unlink(many)

  -- an unchanged file is not read again, a changed one is
  write("style.css", "left.png\n")
  H.falsy(found():find("left.png", 1, true))
  local read_before = index.stats.docs_read
  H.falsy(found():find("left.png", 1, true), "the same answer from the cache")
  H.eq(index.stats.docs_read, read_before, "without reading")
  write("docs/assets/new.png")
  H.contains((found()), "new.png", "a name that is new is looked up")
  H.eq(index.stats.docs_read, read_before + 1)
  write("style.css", "pic.png and new.png\n")
  H.eq((found()), (all:gsub("|pic.png", "")), "a changed file is read again")

  -- one that cannot be read: nothing is called unused
  ---@param label string
  local function refuses(label)
    local list, result = found()
    H.eq(list, "", label .. ": nothing is marked")
    H.eq(result.partial, true, label)
    H.contains(result.reason or "", "document too large or not readable: " .. root .. "/style.css", label)
  end
  write("style.css", "nothing of it, and longer\n")
  local open, max = vim.uv.fs_open, index.MAX_DOC_BYTES
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_open = function(path, ...)
    if vim.endswith(path, "/style.css") then return nil, "EACCES", "EACCES" end
    return open(path, ...)
  end
  refuses("not readable")
  vim.uv.fs_open = open
  index.MAX_DOC_BYTES = 20
  refuses("too large")
  index.MAX_DOC_BYTES = max
  H.contains((found()), "left.png", "readable again")

  vim.fn.delete(root, "rf")
end
