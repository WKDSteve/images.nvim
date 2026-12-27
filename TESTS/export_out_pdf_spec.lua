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
  end)

  for _, name in ipairs({ "pdfport", "images.source", "images.convert" }) do
    package.loaded[name] = saved[name]
  end
end
