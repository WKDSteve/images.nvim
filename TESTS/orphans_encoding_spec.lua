-- TESTS/orphans_encoding_spec.lua — the name of an image counts in every encoding a file may have and in every form a
-- character may be written in: UTF-8, UTF-16 with and without a mark, Latin-1, composed and decomposed, upper and
-- lower case, `%28`, `\u0028`, `&#40;`. What cannot be told apart counts as used.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local root = index.norm(vim.uv.fs_realpath(base) or base)
  local function write(rel, text)
    H.write(root .. "/" .. rel, text)
    return root .. "/" .. rel
  end
  write(".git/config", "[core]\n")
  write("docs/doc.md", "nothing\n")

  ---Whether the image `name` is in use when `text` stands in the file `rel`.
  ---@param name string
  ---@param rel string
  ---@param text string
  ---@return boolean used
  local function used(name, rel, text)
    local image = write("docs/assets/" .. name, "x")
    local file = write(rel, text)
    index.clear_cache(root)
    local result = index.scan_sync(root)
    H.eq(result.partial, false, tostring(result.reason))
    vim.uv.fs_unlink(image)
    vim.uv.fs_unlink(file)
    local listed = false
    for path in pairs(result.orphans) do
      listed = listed or vim.fs.basename(path) == name
    end
    return not listed
  end
  ---@param label string
  local function keeps(name, rel, text, label)
    H.eq(used(name, rel, text), true, ("%s in %s, %s"):format(name, rel, label))
  end
  local function offers(name, rel, text, label)
    H.eq(used(name, rel, text), false, ("%s in %s, %s"):format(name, rel, label))
  end
  ---@param text string UTF-8, no character beyond U+FFFF
  ---@param order "le"|"be"
  local function utf16(text, order)
    local out = {}
    for _, char in ipairs(vim.fn.split(text, "\\zs")) do
      local code = vim.fn.char2nr(char, true)
      local low, high = string.char(code % 256), string.char(math.floor(code / 256))
      out[#out + 1] = order == "le" and low .. high or high .. low
    end
    return table.concat(out)
  end
  local function latin1(text)
    return (text:gsub("[\194\195][\128-\191]", function(char)
      return string.char(vim.fn.char2nr(char, true))
    end))
  end

  local ran, failure = pcall(function()
    local name = "größe.png"
    local FILES = { "docs/page.md", "docs/page.html", "notes.txt", "data.csv", "main.tex", "Makefile" }
    for _, rel in ipairs(FILES) do
      for _, written in ipairs({ "größe.png", "GRÖSSE.PNG", "GRÖßE.PNG" }) do
        local text = "Übersicht\n![](assets/" .. written .. ")\n"
        if written ~= "GRÖSSE.PNG" then -- that is another name
          keeps(name, rel, text, "UTF-8")
          keeps(name, rel, latin1(text), "Latin-1")
          for _, order in ipairs({ "le", "be" }) do
            keeps(name, rel, (order == "le" and "\255\254" or "\254\255") .. utf16(text, order), "UTF-16 with a mark")
            keeps(name, rel, utf16(text, order), "UTF-16 without one")
          end
        end
      end
      for _, order in ipairs({ "le", "be" }) do
        -- the first 8 KiB hold no ASCII letter
        keeps(name, rel, utf16(("図"):rep(5000) .. " assets/größe.png", order), "UTF-16 that begins with other letters")
        keeps(name, rel, utf16("図" .. ("a"):rep(2000) .. " assets/größe.png", order), "UTF-16 that begins with one")
        keeps("ł.png", rel, utf16("x ł.png", order), "a letter of two ASCII bytes")
        keeps("łódź.png", rel, utf16("a ŁÓDŹ.png b", order), "letters beyond Latin-1")
      end
      -- composed in the text and decomposed in the name of the file, as macOS writes it, and the other way round
      local decomposed = "gro\204\136ße.png"
      keeps(name, rel, "x assets/" .. decomposed, "decomposed")
      keeps(name, rel, "x assets/GRO\204\136ßE.png", "decomposed, upper case")
      keeps(decomposed, rel, "x assets/" .. name, "a decomposed name")
      keeps(decomposed, rel, latin1("x assets/" .. name), "a decomposed name in Latin-1")
      keeps("が.png", rel, "x か\227\130\153.png", "decomposed, Japanese")
      keeps("한.png", rel, "x \225\132\146\225\133\161\225\134\171.png", "decomposed, Korean")
      -- another encoding: what cannot be told apart is in use
      keeps(name, rel, "x gr\148\225e.png", "code page 437")
      keeps("図1.png", rel, "x \144}1.png", "Shift JIS, whose second byte is an ASCII one")

      -- written in some other form
      for form, label in pairs({
        ["pic%2528a%2529.png"] = "encoded twice",
        ["pic%28a%29.png"] = "encoded for a URL",
        ["pic\\u0028a\\u0029.png"] = "escaped, JSON",
        ["pic\\x28a\\x29.png"] = "escaped, a string",
        ["pic\\u{28}a\\u{29}.png"] = "escaped, JavaScript",
        ["pic\\050a\\051.png"] = "escaped, octal",
        ["pic&#40;a&#x29;.png"] = "an entity",
        ["pic&lpar;a&rpar;.png"] = "an entity with a name",
        ["pic&amp;#40;a&amp;#41;.png"] = "an entity in an entity",
        ["pic\\(a\\).png"] = "a backslash",
        ["pic\\\\(a\\\\).png"] = "a backslash in a string",
        ["docs\\/assets\\/pic(a).png"] = "slashes of JSON",
      }) do
        keeps("pic(a).png", rel, "x " .. form .. " y", label)
      end
      for form, label in pairs({
        ["gr%F6%DFe.png"] = "Latin-1 in a URL",
        ["gr%94%E1e.png"] = "code page 437 in a URL",
        ["GR%D6%dfE.png"] = "Latin-1 in a URL, upper case",
        ["gr%C3%B6%C3%9Fe.png"] = "UTF-8 in a URL",
        ["gro%CC%88%C3%9Fe.png"] = "UTF-8 in a URL, decomposed",
        ["gr\\u00f6\\u00DFe.png"] = "JSON",
        ["gr\\303\\266\\303\\237e.png"] = "a path as git quotes it",
        ["gr&#246;&#xDF;e.png"] = "an entity",
        ["gr&ouml;&szlig;e.png"] = "an entity with a name",
      }) do
        keeps(name, rel, "x " .. form .. " y", label)
      end
      keeps("\240\159\144\177.png", rel, "x \\ud83d\\udc31.png", "a pair of JSON")
      keeps("my pic.png", rel, "?file=my+pic.png", "a form")
      -- names that are put together, and without the extension
      keeps(name, rel, latin1("![](assets/größe)"), "without its extension")
      keeps(name, rel, latin1("\\includegraphics{assets/größe}"), "the argument of a command")
      keeps(name, rel, "![](assets/gr\148\225e)", "code page 437, without its extension")
      keeps(name, rel, "\\includegraphics{assets/gr\148\225e}", "code page 437, the argument of a command")
      keeps("pic-a.png", rel, '"![](assets\\/pic\\u002da)"', "a link in a string, without the extension")

      -- and it is still told what is not there
      offers(name, rel, "Übersicht grüne.png grö-e.png" .. (rel == "main.tex" and "" or " größe"), "other names")
      offers(name, rel, latin1("Übersicht grau.png"), "Latin-1, another name")
      offers(name, rel, utf16("Übersicht grau.png", "le"), "UTF-16, another name")
      offers("pic(a).png", rel, "pic%28b%29.png pic\\u0028.png &lpar;a&rpar;.png", "other forms, another name")
    end
    offers("bild-ö.png", "docs/page.md", "![](assets/bild-ä.png) 100% &amp; \\_", "UTF-8 tells them apart")
    keeps("bild-ö.png", "docs/page.md", latin1("![](assets/bild-ä.png)"), "Latin-1 may be another encoding: in doubt used")

    -- a form of its own does not take the meaning from the links beside it
    write("other/assets/pic.png", "x")
    offers("pic.png", "docs/page.md", "a\\_b 50%25 ![](../other/assets/pic.png)", "a link to another file of that name")
    keeps("pic.png", "docs/page.md", "a\\_b ![](../other/assets/pic.png) pi%63.png", "and one that is not")

    -- in parts, over the border of two of them
    local max = index.MAX_DOC_BYTES
    index.MAX_DOC_BYTES = 1000
    local STEP = 256 * 1024
    for _, shift in ipairs({ 1, 9, 20 }) do
      keeps("pic(a).png", "dump.json", ("x"):rep(STEP - shift) .. "pic\\u0028a\\u0029.png" .. ("x"):rep(STEP), "in parts")
      keeps(name, "dump.sql", ("x"):rep(STEP - shift) .. latin1("größe.png") .. ("x"):rep(STEP), "Latin-1 in parts")
    end
    offers(
      "bild-ö.png",
      "dump.sql",
      ("ä"):rep(STEP) .. "bild-ä.png" .. ("ä"):rep(STEP),
      "a letter cut in two is no other encoding"
    )
    offers("bild-ö.png", "dump.sql", "x" .. ("ä"):rep(STEP) .. "bild-ä.png" .. ("ä"):rep(STEP), "nor here")
    index.MAX_DOC_BYTES = max
  end)
  vim.fn.delete(root, "rf")
  H.ok(ran, tostring(failure))
end
