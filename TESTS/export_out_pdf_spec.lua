-- TESTS/export_out_pdf_spec.lua — `--out` of an export is overwritten, so it has to name a PDF.

---@param H table harness from TESTS/harness.lua
return function(H)
  local saved = {}
  for _, name in ipairs({ "pdfport", "images.source", "images.convert" }) do
    saved[name] = package.loaded[name]
  end
  local targets = {}
  package.loaded["pdfport"] = {
    can_create = function()
      return true
    end,
    create = function(opts)
      targets[#targets + 1] = opts.output
    end,
  }
  package.loaded["images.source"] = {
    to_write = function(path)
      return path
    end,
  }
  package.loaded["images.convert"] = nil
  local convert = require("images.convert")

  H.tmpdir(function(dir)
    H.write(dir .. "/a.png", "a")
    H.write(dir .. "/title.png", "title")
    for _, name in ipairs({ "title.png", "notes.md", "report" }) do
      local err = convert.to_pdf_multi({ dir .. "/a.png" }, dir .. "/" .. name)
      H.contains(err, ".pdf", "refused: " .. name)
    end
    H.eq(#targets, 0, "nothing was started")
    H.eq(convert.to_pdf_multi({ dir .. "/a.png" }, dir .. "/all.PDF"), nil, "a PDF in either case is taken")
    H.eq(#targets, 1, "and started")

    -- an `--out` that exists is only replaced after a yes
    local images = require("images")
    local set = require("images.export_set")
    local real_confirm, asked, answer = set.confirm_overwrite, 0, false
    set.confirm_overwrite = function()
      asked = asked + 1
      return answer
    end
    H.write(dir .. "/kept.pdf", "kept")
    H.eq(images.export_set(dir .. "/*.png", dir .. "/kept.pdf"), false, "a no keeps the file")
    H.eq(asked, 1, "after asking")
    H.eq(#targets, 1, "nothing was started")
    images.export_set(dir .. "/*.png", dir .. "/kept.pdf", { yes = true })
    H.eq(asked, 1, "--yes does not ask")
    H.eq(#targets, 2, "and starts")
    answer = true
    images.export_set(dir .. "/*.png", dir .. "/kept.pdf")
    H.eq(#targets, 3, "a yes starts")
    images.export_set(dir .. "/*.png", dir .. "/new.pdf")
    H.eq(asked, 2, "a new name is not asked about")
    set.confirm_overwrite = real_confirm
  end)

  for _, name in ipairs({ "pdfport", "images.source", "images.convert" }) do
    package.loaded[name] = saved[name]
  end
end
