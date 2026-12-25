-- TESTS/export_set_spec.lua -- `:Image export <dir|glob>`: which files make the PDF, in which order, when it asks.
--
-- Real files in a scratch directory; the conversion itself is stubbed at `images.convert.to_pdf_multi` (its argv is
-- convert_spec's), so this needs no magick and pins what is this feature's own: the selection, the natural order, the
-- extension filter, "no match" as a message, the question above `export.confirm_over`, and that a real file is never
-- taken for a glob.

---@param H table harness from TESTS/harness.lua
return function(H)
  local set = require("images.export_set")
  local convert = require("images.convert")
  local images = require("images")

  local base = vim.fs.normalize(vim.fn.tempname()) .. "_export_set"
  local function touch(rel)
    local p = base .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(p), "p")
    vim.fn.writefile({ "GIF89a" }, p)
    return p
  end
  ---@return string the relative names, `|`-joined (H.eq compares by identity, not by content)
  local function names(list)
    return table.concat(
      vim.tbl_map(function(p)
        return p:sub(#base + 2)
      end, list),
      "|"
    )
  end
  local function join(...)
    return table.concat({ ... }, "|")
  end

  touch("shots/page10.png")
  touch("shots/page2.png")
  touch("shots/Alpha1.PNG")
  touch("shots/notes.txt")
  touch("shots/cover.jpg")
  touch("shots/sub/deep.png")
  touch("shots/odd[1].png")

  -- ── is_set ───────────────────────────────────────────────────────────────
  H.ok(set.is_set(base .. "/shots/*.png"), "is_set: a glob")
  H.ok(set.is_set(base .. "/shots"), "is_set: a directory")
  H.falsy(set.is_set(base .. "/shots/page2.png"), "is_set: a plain file is one image")
  H.falsy(set.is_set(base .. "/shots/odd[1].png"), "is_set: an existing file with brackets in its name is still one file")
  H.falsy(set.is_set(nil), "is_set: nothing")
  H.falsy(set.is_set(""), "is_set: an empty string")
  H.falsy(set.is_set(base .. "/missing.png"), "is_set: a missing plain name is not a set")

  -- ── icase_extension: pure, so it proves the Linux case on any system ─────
  H.eq(set.icase_extension("/a/**/*.png"), "/a/**/*.[pP][nN][gG]", "icase_extension: the extension matches in any case")
  H.eq(set.icase_extension("/a/page*.PNG"), "/a/page*.[pP][nN][gG]", "icase_extension: an upper-case extension too")
  H.eq(set.icase_extension("/a/*.p?g"), "/a/*.p?g", "icase_extension: an extension with a pattern stays as written")
  H.eq(set.icase_extension("/a/*"), "/a/*", "icase_extension: no extension, nothing to rewrite")
  H.eq(set.icase_extension("/a.b/*"), "/a.b/*", "icase_extension: a dot in a folder name is not an extension")

  -- ── collect: directory ───────────────────────────────────────────────────
  H.eq(
    names(set.collect(base .. "/shots")),
    join("shots/Alpha1.PNG", "shots/cover.jpg", "shots/odd[1].png", "shots/page2.png", "shots/page10.png"),
    "collect: a directory gives its images, natural order (page2 before page10), case ignored, no txt, no subfolder"
  )
  -- ── collect: glob ────────────────────────────────────────────────────────
  H.eq(
    names(set.collect(base .. "/shots/page*.png")),
    join("shots/page2.png", "shots/page10.png"),
    "collect: a glob keeps only its matches"
  )
  H.eq(
    names(set.collect(base .. "/shots/**/*.png")),
    join("shots/Alpha1.PNG", "shots/odd[1].png", "shots/page2.png", "shots/page10.png", "shots/sub/deep.png"),
    "collect: ** recurses"
  )
  H.eq(
    names(set.collect(base .. "/shots/*", { "jpg" })),
    join("shots/cover.jpg"),
    "collect: the extension list is the filter (a glob that matches everything still keeps only images)"
  )
  H.eq(#set.collect(base .. "/shots/*.gif"), 0, "collect: no match is an empty list")
  touch("odd[dir]/one.png")
  H.eq(
    names(set.collect(base .. "/odd[dir]")),
    join("odd[dir]/one.png"),
    "collect: a directory whose name holds [ ] is listed, not read as a pattern"
  )

  -- ── export_set ───────────────────────────────────────────────────────────
  local real_to_pdf_multi, real_confirm = convert.to_pdf_multi, set.confirm
  local got, asked, answer = nil, 0, true
  ---@diagnostic disable-next-line: duplicate-set-field
  convert.to_pdf_multi = function(paths, out, _)
    got = { paths = paths, out = out }
    return nil
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  set.confirm = function()
    asked = asked + 1
    return answer
  end
  local config = require("images.config")
  local prev = config.get()
  local ok, err = pcall(function()
    H.ok(images.export(base .. "/shots/page*.png", base .. "/out.pdf"), "export: a glob is started")
    H.eq(names(got.paths), join("shots/page2.png", "shots/page10.png"), "export: the matches, in order, make the PDF")
    H.eq(vim.fs.normalize(got.out), base .. "/out.pdf", "export: --out is the target")
    H.eq(asked, 0, "export: a small set is not asked about")

    -- a target is a name, not a pattern: no other file, no buffer name, nothing from 'wildignore'
    vim.o.wildignore = "*.pdf"
    for _, name in ipairs({ "plain.pdf", "[ab] shots.pdf", "C# 100%.pdf" }) do
      images.export(base .. "/shots/page*.png", base .. "/" .. name)
      H.eq(vim.fs.normalize(got.out), base .. "/" .. name, "export: --out=" .. name .. " is taken as written")
    end
    vim.o.wildignore = ""

    got = nil
    H.falsy(images.export(base .. "/shots/*.gif"), "export: no match starts nothing")
    H.eq(got, nil, "export: ...and makes no PDF")

    config.setup({ export = { confirm_over = 2 } })
    got = nil
    answer = false
    H.falsy(images.export(base .. "/shots"), "export: a set above the limit is asked about, and a no stops it")
    H.eq(asked, 1, "export: ...asked once")
    H.eq(got, nil, "export: ...nothing was made")
    answer = true
    H.ok(images.export(base .. "/shots"), "export: a yes goes on")
    H.eq(#got.paths, 5, "export: ...with every image of the directory")
    asked, got = 0, nil
    H.ok(images.export(base .. "/shots", nil, { yes = true }), "export: --yes goes on without asking")
    H.eq(asked, 0, "export: ...and does not ask")
    config.setup({ export = { confirm_over = 0 } })
    asked = 0
    images.export(base .. "/shots")
    H.eq(asked, 0, "export: confirm_over = 0 never asks")
  end)
  convert.to_pdf_multi, set.confirm = real_to_pdf_multi, real_confirm
  config.setup(prev)
  vim.fn.delete(base, "rf")
  if not ok then error(err, 0) end

  -- ── folders and files really named `$NAME` while the variable is set ─────
  H.tmpdir(function(dir)
    dir = vim.fs.normalize(vim.uv.fs_realpath(dir) or dir, { expand_env = false })
    for _, name in ipairs({
      "$IMAGES_SPEC_SET/$IMAGES_SPEC_SET.png",
      "$IMAGES_SPEC_SET/val.png",
      "val/other.png",
      "xIMAGES_SPEC_SET/x.png",
    }) do
      vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name), "p")
      H.write(dir .. "/" .. name, "x")
    end
    vim.env.IMAGES_SPEC_SET = "val"
    local good, why = pcall(function()
      ---@param spec string
      ---@return string
      local function found(spec)
        return table.concat(
          vim.tbl_map(function(path)
            return path:sub(#dir + 2)
          end, set.collect(spec)),
          "|"
        )
      end
      local literal = "$IMAGES_SPEC_SET/$IMAGES_SPEC_SET.png|$IMAGES_SPEC_SET/val.png"
      H.eq(found(dir .. "/$IMAGES_SPEC_SET"), literal, "the images of the folder itself, by their own names")
      H.eq(found(dir .. "/$IMAGES_SPEC_SET/*.png"), literal, "...by a glob as well")
      H.falsy(set.is_set(dir .. "/$IMAGES_SPEC_SET/$IMAGES_SPEC_SET.png"), "an image is one image")
      H.write(dir .. "/$IMAGES_SPEC_SET/a[1].png", "x")
      H.falsy(set.is_set(dir .. "/$IMAGES_SPEC_SET/a[1].png"), "...also one that looks like a glob")
      vim.uv.fs_unlink(dir .. "/$IMAGES_SPEC_SET/$IMAGES_SPEC_SET.png")
      vim.fn.mkdir(dir .. "/$IMAGES_SPEC_SET/$IMAGES_SPEC_SET.png")
      H.ok(set.is_set(dir .. "/$IMAGES_SPEC_SET/$IMAGES_SPEC_SET.png"), "and a folder a folder")
      -- typed by the user: expanded
      vim.env.IMAGES_SPEC_ROOT = dir
      H.eq(found("$IMAGES_SPEC_ROOT/$IMAGES_SPEC_SET"), "val/other.png", "a typed variable is expanded")
      H.eq(found("$IMAGES_SPEC_ROOT/$IMAGES_SPEC_SET/*.png"), "val/other.png", "...in a glob as well")
      H.ok(set.is_set("$IMAGES_SPEC_ROOT/$IMAGES_SPEC_SET"))
    end)
    vim.env.IMAGES_SPEC_SET, vim.env.IMAGES_SPEC_ROOT = nil, nil
    if not good then error(why, 0) end
  end)

  -- ── 'wildignore' is about completion, not about which pictures exist ─────
  H.tmpdir(function(dir)
    for _, name in ipairs({ "one.png", "two.png" }) do
      local fd = assert(io.open(dir .. "/" .. name, "wb"))
      fd:write("x")
      fd:close()
    end
    local saved = vim.o.wildignore
    vim.o.wildignore = "*.png,*.pdf"
    local files = require("images.export_set").collect(dir .. "/*.png")
    vim.o.wildignore = saved
    H.eq(#files, 2, "a glob finds pictures that 'wildignore' names")
  end)
end
