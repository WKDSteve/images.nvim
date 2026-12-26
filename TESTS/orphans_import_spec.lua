-- TESTS/orphans_import_spec.lua — images that a document uses by way of an import, a component, a shortcode or code.
-- An image that is in use must never be offered for deletion: what cannot be told counts as used.

---@param H table harness from TESTS/harness.lua
return function(H)
  H.git_ignores()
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
  write(".git/config", '[remote "origin"]\n\turl = git@github.com:someone/my-site.git\n')
  write("docs/doc.md", "nothing\n")
  for _, name in ipairs({ "pic.png", "it's.png", "left.png" }) do
    write("docs/assets/" .. name)
  end
  write("docs/assets/pic-dark.webp")
  -- of the same name: a path that leads there says nothing about the one in docs
  write("other/assets/pic.png")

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
  local all, rest = "it's.png|left.png|pic-dark.webp|pic.png", "it's.png|left.png|pic-dark.webp"
  H.eq((found()), all, "fixture: nothing is linked")

  ---@param file string
  ---@param text string
  ---@param expected? string
  local function keeps(file, text, expected)
    local path = write("docs/" .. file, text .. "\n")
    index.clear_cache(root) -- the file before it may have been as large, and written in the same tick of the clock
    H.eq((found()), expected or rest, file .. ": " .. text)
    vim.uv.fs_unlink(path)
  end

  -- ── MDX, Quarto, R Markdown: the name anywhere in the text ────────────────
  for _, text in ipairs({
    'import pic from "./assets/pic.png"',
    "import './assets/pic.png'",
    'import pic from "./assets/pic.png?url"',
    'import pic from "./assets/pic.png?raw"',
    'const pic = await import("./assets/pic.png")',
    "<Figure img={require('./assets/pic.png')} />",
    'export { default as pic } from "./assets/pic.png"',
    '<Figure src="./assets/pic.png" />',
    "<Figure src={`./assets/pic.png`} />",
    '<img srcSet="./assets/pic.png 2x" />',
    '<Card cover="./assets/pic.png" />',
    'import pic from "@/assets/pic.png"',
    '<Card cover="/assets/pic.png" />',
    'import pic from "../other/assets/pic.png"',
  }) do
    keeps("page.mdx", text)
  end
  for _, text in ipairs({
    "{{< video assets/pic.png >}}",
    '{{< lightbox "assets/pic.png" >}}',
    "---\nimage: assets/pic.png\n---",
    "text\n\n---\ncover: assets/pic.png\n---",
    '## Slide {background-image="assets/pic.png"}',
    "```{=html}\n<object data='assets/pic.png'></object>\n```",
    '```{r}\nknitr::include_graphics("assets/pic.png")\n```',
  }) do
    keeps("page.qmd", text)
  end
  keeps("page.Rmd", '```{r}\nknitr::include_graphics("assets/pic.png")\n```')
  keeps("page.mdx", "import pic from './assets/it\\'s.png'", "left.png|pic-dark.webp|pic.png")

  -- one that is open with changes, and the one the command starts from
  local page = write("docs/page.mdx", "nothing\n")
  local buf = vim.fn.bufadd(page)
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'import pic from "@/assets/pic.png"' })
  H.eq((found()), rest, "not written yet")
  vim.bo[buf].modified = false
  local offered = vim.tbl_map(function(o)
    return o.rel
  end, (orphans.find(buf)))
  table.sort(offered)
  H.eq(table.concat(offered, "|"), rest, "only the open buffer imports it")
  vim.api.nvim_buf_delete(buf, { force = true })

  -- kept by the size and time of the file, for the links and for the names
  write("docs/page.mdx", 'import pic from "@/assets/pic.png"\n')
  H.eq((found()), rest)
  local read_before = index.stats.docs_read
  H.eq((found()), rest, "the same answer from the cache")
  H.eq(index.stats.docs_read, read_before, "without reading")
  write("docs/page.mdx", "nothing any more\n")
  H.eq((found()), all, "a changed document is read again")

  -- one that cannot be read
  write("docs/page.mdx", "changed once more, and longer\n")
  local open = vim.uv.fs_open
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_open = function(path, ...)
    if vim.endswith(path, "/page.mdx") then return nil, "EACCES", "EACCES" end
    return open(path, ...)
  end
  local list, result = found()
  vim.uv.fs_open = open
  H.eq(list, "", "nothing is marked while a document is not readable")
  H.contains(result.reason or "", "/page.mdx")
  vim.uv.fs_unlink(page)

  -- ── Markdown and HTML: a quoted path, wherever it stands ──────────────────
  for _, case in ipairs({
    { "page.md", 'import pic from "./assets/pic.png"' },
    { "page.md", "import './assets/pic.png?url'" },
    { "page.md", "<Figure img={require('./assets/pic.png')} />" },
    { "page.md", '<Card cover="@/assets/pic.png" />' },
    { "page.html", '<meta property="og:image" content="assets/pic.png">' },
    { "page.html", "<script>it = 'x'; load('assets/pic.png')</script>" },
  }) do
    keeps(case[1], case[2])
  end

  -- ── a name that is put together when the page is built: every one it may be ──
  for _, text in ipairs({
    "<img src={`./assets/${name}-dark.webp`} />",
    '<img src={"./assets/" + name + "-dark.webp"} />',
    '<img :src="`/assets/${name}-dark.webp`">',
    "![]({{ page.name }}-dark.webp)",
    'const all = import.meta.glob("./assets/*.{webp,avif}")',
    "const all = require.context('./assets', false, /\\.(webp|avif)$/)",
  }) do
    keeps("page.mdx", text, "it's.png|left.png|pic.png")
    keeps("page.md", text, "it's.png|left.png|pic.png")
    keeps("page.css", text, "it's.png|left.png|pic.png")
  end
  keeps("page.qmd", 'knitr::include_graphics(paste0("assets/", name, ".webp"))', "it's.png|left.png|pic.png")
  keeps("page.qmd", 'knitr::include_graphics(sprintf("assets/pic%02d.webp", 1))', "it's.png|left.png|pic.png")
  keeps("page.mdx", 'if (extension === ".webp") {}', all) -- names none
  for _, case in ipairs({ -- a variable without braces
    { "run.sh", "show assets/$name-dark.webp" },
    { "run.sh", 'show "assets/$name.webp"' },
    { "page.php", '<img src="assets/$name-dark.webp">' },
    { "run.bat", "start assets\\%name%-dark.webp" },
    { "run.bat", "start assets\\%dir%.webp" }, -- begins like `%d`
    { "main.c", 'printf("assets/pic%i.webp", 1);' },
  }) do
    keeps(case[1], case[2], "it's.png|left.png|pic.png")
  end
  keeps("run.sh", "show assets/$name-light.webp", all)
  keeps("page.txt", "assets/%c3%a4.webp", all) -- an encoded letter is no variable
  keeps("page.md", "![](assets/$IMAGES_NO_SUCH_VAR-dark.webp)", all) -- a link shows the file the variable leads to

  keeps("page.md", 'import pic from "../other/assets/pic.png"', all) -- leads to another file

  -- ── Markdown and HTML: the name anywhere in the text ──────────────────────
  for _, text in ipairs({
    "the screenshot is in pic.png",
    "```{figure} assets/pic.png\n:name: x\n```", -- MyST
    "```{image} pic.png\n```",
    ":::{figure} /static/PIC.png\n:::",
    "```{image} assets/pic.*\n```", -- Sphinx chooses the format
    "`cp assets/pic.{png,webp} there`",
    "{{< figure src=pic.png >}}", -- Hugo
    "{{< figure src=../other/assets/pic.png >}}",
    '{{% figure src="../other/assets/pic.png" %}}',
    "{{< video assets/pic.png >}}", -- Quarto
    "\\includegraphics{assets/pic.png}",
    "![](https://example.org/pic.png)",
    "![](../other/assets/none/pic.png)",
  }) do
    keeps("page.md", text)
    keeps("page.html", text)
  end
  -- ── the only name that says nothing: a link to another file of this name, which is there ──
  for _, text in ipairs({
    "![](../other/assets/pic.png)",
    "![](<../other/assets/pic.png>)",
    "[x](../other/assets/pic.png 'title')",
    "[b]: ../other/assets/pic.png",
    '<img src="../other/assets/pic.png">',
    "<a href = ../other/assets/pic.png>",
    "<img poster='../other/assets/pic.png'>",
    "const x = require('../other/assets/pic.png')",
  }) do
    keeps("page.md", text, all)
    keeps("page.md", text .. "\n\nand pic.png", rest)
    keeps("page.md", "ẞ " .. text) -- lower case is of another length: in doubt used
  end
  -- another file that is gone in the meantime, with the document as it was
  local moved = write("docs/page.md", "![](../other/assets/pic.png)\n")
  H.eq((found()), all)
  vim.uv.fs_rename(root .. "/other/assets/pic.png", root .. "/other/assets/gone.png")
  H.eq((found()), rest, "the link leads nowhere now")
  vim.uv.fs_rename(root .. "/other/assets/gone.png", root .. "/other/assets/pic.png")
  vim.uv.fs_unlink(moved)

  -- ── a TeX command names it without the extension, in every kind of file ───
  for _, text in ipairs({
    "\\includegraphics{assets/pic}",
    "\\includegraphics[width=.5\\textwidth]{assets/PIC}",
    "\\includegraphics[width=5cm]\n  {pic}",
    "\\includegraphics{\\figures/pic}",
    "\\epsfig{file=assets/pic,width=5cm}",
    "\\externalfigure[pic]",
  }) do
    for _, file in ipairs({ "page.md", "page.qmd", "page.Rmd", "page.html", "page.ipynb", "page.tex" }) do
      keeps(file, text)
    end
  end
  keeps("page.md", "\\includegraphics{assets/pi}", all)
  keeps("page.md", "{assets/pic}", all) -- no command

  -- ── a link without the extension, which Pandoc and Quarto add ─────────────
  keeps("page.qmd", "![](assets/pic)")
  keeps("page.md", "![](<assets/PIC>)")
  keeps("page.md", "![](assets/pi)", all)
  -- ── a document that another one takes in: its links start from there then ──
  local part = write("other/part.md", "![](assets/pic.png)\n")
  H.eq((found()), all, "fixture: the link leads to the image beside the part")
  keeps("page.qmd", "{{< include ../other/part.md >}}")
  keeps("page.md", "<!--@include: ./somewhere/part.md-->")
  keeps("page.md", '--8<-- "part.md"')
  keeps("page.Rmd", "```{r, child='../other/part.md'}\n```")
  keeps("page.Rmd", "```{r, child=c('../other/part.md')}\n```")
  keeps("page.md", "part.md is mentioned", all) -- its link leads to the image beside it
  vim.uv.fs_unlink(part)
  part = write("other/chapter.md", "![](assets/pic.png)\n")
  keeps("page.qmd", "{{< include /chapter.md >}}")
  keeps("page.qmd", "{{< include chapter.md >}}")
  vim.uv.fs_unlink(part)
  part = write("dist/part.inc", "![](assets/pic.png)\n")
  H.eq((found()), all, "fixture: that folder is not entered")
  keeps("page.qmd", "{{< include ../dist/part.inc >}}")
  local BINARY = ("\1\0\2\0\0\3"):rep(20)
  write("dist/part.inc", BINARY .. " pic.png\n")
  keeps("page.qmd", "{{< include ../dist/part.inc >}}", all)
  vim.uv.fs_unlink(part)
  -- ── the other files a page is made of ─────────────────────────────────────
  for ext in
    (
      "astro vue svelte jsx tsx js ts mjs yml yaml toml json xhtml xml asc txt org norg wiki typ textile mdown mdc "
      .. "canvas excalidraw njk liquid hbs ejs pug erb php styl pcss Rnw R py jl svg"
    ):gmatch("%S+")
  do
    keeps("page." .. ext, 'x "@/assets/pic.png"')
  end
  keeps("Card.astro", "<img src={`./assets/${name}-dark.webp`} />", "it's.png|left.png|pic.png")
  local drawing = write("docs/assets/drawing.svg", '<svg docname="drawing.svg"/>')
  H.eq((found()), "drawing.svg|" .. all, "an SVG does not keep itself by its own name")
  vim.uv.fs_unlink(drawing)
  local component = write("docs/Card.vue", "changed since, and not readable\n")
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_open = function(path, ...)
    if vim.endswith(path, "/Card.vue") then return nil, "EACCES", "EACCES" end
    return open(path, ...)
  end
  list, result = found()
  vim.uv.fs_open = open
  H.eq(list, "", "nothing is marked while a component is not readable")
  H.contains(result.reason or "", "/Card.vue")
  vim.uv.fs_unlink(component)
  -- ── a program beside its README ───────────────────────────────────────────
  for ext in ("lua rs go c cpp cs java kt swift dart rb sh ps1 gd qml ini desktop"):gmatch("%S+") do
    keeps("main." .. ext, 'load("assets/pic.png")')
  end
  keeps("main.lua", 'load("assets/" .. name .. ".webp")', "it's.png|left.png|pic.png")
  keeps("main.lua", 'entry(name, 100, ".webp")', all)
  keeps("main.js", 'const file = [name, "-dark.webp"].join("")', "it's.png|left.png|pic.png")
  keeps("main.lua", 'write(name .. ".webp.part")', all)
  -- ── any file that is text, whatever its name ──────────────────────────────
  for _, name in ipairs({ "Makefile", ".env", "data.csv", "run.log", "page.zz9", "page.c++", "README", "page.md~", "x.sql" }) do
    keeps(name, "x assets/pic.png")
    if name ~= "data.csv" and name ~= "run.log" and name ~= "x.sql" then
      keeps(name, BINARY .. " assets/pic.png", all) -- a binary file of an unknown kind
    end
    keeps(name, "x\0y assets/pic.png") -- a text with a zero byte in it
    keeps(name, "x\0yz\0 some words assets/pic.png") -- or two
    keeps(name, ("x"):rep(8200) .. "\0 pic.png") -- begins like a text
    keeps(name, "\\includegraphics{assets/pic}")
    keeps(name, "assets/pic", all)
  end
  keeps("macros.sty", "\\newcommand\\fig{x} pic")
  for _, name in ipairs({ "a.zip", "a.PDF", "a.woff2", "a.mp4", "a.tif" }) do
    keeps(name, "pic.png", all) -- known to be no text: not opened
  end
  local wide = ("pic.png"):gsub(".", "%0\0")
  keeps("page.csv", "\255\254" .. wide)
  keeps("page.csv", "\254\255\0" .. wide)
  keeps("page.csv", wide)
  keeps("page.csv", "\0" .. wide)

  -- a binary one is not read as a whole, and only once
  local max = index.MAX_DOC_BYTES
  index.MAX_DOC_BYTES = 100
  local blob = write("docs/big.data", BINARY .. ("x"):rep(200))
  H.eq((found()), all, "a large binary file does not end the search")
  local real_open, opened = vim.uv.fs_open, 0
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_open = function(path, ...)
    if vim.endswith(path, "/big.data") then opened = opened + 1 end
    return real_open(path, ...)
  end
  local added = write("docs/assets/new.png")
  H.eq((found()), (all:gsub("|pic%-dark", "|new.png%0")), "a name that is new is looked up")
  vim.uv.fs_open = real_open
  vim.uv.fs_unlink(added)
  H.eq(opened, 0, "known from the scan before")
  write("docs/big.data", ("x"):rep(#BINARY + 200))
  -- as large as before: within one tick of the clock it would pass for the file the scan knows
  assert(vim.uv.fs_utime(blob, 1700000000, 1700000000))
  list, result = found()
  H.eq(list, "", "a large text may name anything")
  H.contains(result.reason or "", "file too large to be searched: " .. root .. "/docs/big.data")
  index.MAX_DOC_BYTES = max
  vim.uv.fs_unlink(blob)

  -- one that is gone between the walk and the search, a link to one, to a folder and to nowhere
  local brief = write("docs/brief", "x")
  local real_stat = vim.uv.fs_stat
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.uv.fs_stat = function(path, ...)
    if vim.endswith(path, "/brief") then vim.uv.fs_unlink(path) end
    return real_stat(path, ...)
  end
  list, result = found()
  vim.uv.fs_stat = real_stat
  H.eq(vim.uv.fs_stat(brief), nil, "fixture: it is gone")
  H.eq(list, "", "a file that is gone may have moved to a folder that was read already")
  H.contains(result.reason or "", "file gone during the search: ")
  local behind = write("dist/behind", "assets/pic.png")
  if vim.uv.fs_symlink(behind, root .. "/docs/shown") then -- Windows: with a privilege
    H.eq((found()), rest, "a link to a text file")
    vim.uv.fs_unlink(root .. "/docs/shown")
    vim.uv.fs_symlink(root .. "/other", root .. "/docs/folder", { dir = true })
    vim.uv.fs_symlink(root .. "/nowhere", root .. "/docs/lost")
    list, result = found()
    H.eq(list, all, "a link to a folder that is searched anyway, or to nowhere, holds no text")
    H.eq(result.reason, nil)
    vim.uv.fs_unlink(root .. "/docs/folder")
    vim.uv.fs_unlink(root .. "/docs/lost")
  end
  vim.uv.fs_unlink(behind)

  -- what is asked of the names is put together once, not for every file
  local uri = require("lib.nvim.uri")
  local real_encode, encoded, many = uri.encode, 0, {}
  for i = 1, 20 do
    many[i] = write(("docs/many/%d.lua"):format(i), "return 1\n")
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  uri.encode = function(...)
    encoded = encoded + 1
    return real_encode(...)
  end
  index.clear_cache(root)
  list = found()
  uri.encode = real_encode
  H.eq(list, all)
  H.ok(encoded > 0 and encoded < #many, "names encoded: " .. encoded)
  vim.fn.delete(root .. "/docs/many", "rf")

  -- a new file without an extension that is not written yet
  buf = vim.fn.bufadd(root .. "/docs/Justfile")
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "cp assets/pic.png x" })
  H.eq((found()), rest, "not written yet, and of no known kind")
  vim.api.nvim_buf_delete(buf, { force = true })

  -- ── from the top of the site, which may be another folder than that of the project ──
  local top = write("assets/pic.png")
  keeps("page.md", "![](/assets/pic.png)")
  keeps("page.md", "![](../assets/pic.png)", all)
  vim.uv.fs_unlink(top)

  vim.fn.delete(root, "rf")
end
