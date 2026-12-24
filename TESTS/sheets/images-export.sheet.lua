-- Feature images.export (TESTS/sheets/features.lua): `:Image export` writes the image under the cursor as a PDF
-- beside it, through ImageMagick (pdfport.nvim, the other route, is not installed here). magick runs for real where
-- installed; on a runner without it the stand-in takes the call and the sheet proves the PDF it was asked for.
return {
  id = "images.export",
  feature = "images.export",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: :Image export writes the image under the cursor as a PDF beside it",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        -- a policy.xml that forbids PDF (older Debian and Ubuntu) counts as no ImageMagick
        _G.tools({ magick = { usable = function()
          local pdf = vim.fn.tempname() .. ".pdf"
          return pcall(_G.magick, { "-size", "4x4", "xc:white", pdf }) and vim.uv.fs_stat(pdf) ~= nil
        end } })
        _G.desk()]],
      note = "a note that links two images, images.nvim set up; magick real where installed",
    },
    { lua = [[_G.cursor_on("hello.png")]], note = "the cursor on the link to hello.png" },
    { keys = ":Image export<CR>", note = ":Image export" },
    {
      wait = [[_G.real.magick and (_G.noted("exported: ") or _G.loud() ~= "") or #_G.stand_in_calls("magick") >= 1]],
      timeout = 20000,
      note = "the export has answered",
    },
    {
      expect = [[(function()
        if _G.real.magick then
          return _G.eq(_G.loud(), "") and _G.eq(_G.picture(_G.desk_root .. "/assets/hello.pdf"), "PDF")
        end
        local argv = _G.stand_in_calls("magick")[1].argv
        return _G.eq(vim.fn.fnamemodify(argv[#argv], ":e"), "pdf")
      end)()]],
      note = "hello.pdf beside the image, a PDF by its bytes",
    },
    {
      -- read from the file, not through a PDF renderer: ImageMagick would need Ghostscript for that
      expect = [[(function()
        if not _G.real.magick then return true end
        local fd = assert(io.open(_G.desk_root .. "/assets/hello.pdf", "rb"))
        local pdf = fd:read("*a")
        fd:close()
        local _, pages = pdf:gsub("/Type%s*/Page%f[^%a]", "")
        local _, pictures = pdf:gsub("/Subtype%s*/Image", "")
        return _G.eq(pages, 1) and pictures >= 1 and pdf:find("/Width%s+160%f[%D]") ~= nil
          and pdf:find("/Height%s+48%f[%D]") ~= nil
      end)()]],
      note = "one page, and on it the picture with its 160 by 48 pixels",
    },
  },
  manual = {
    "Once: the exported PDF opens in a PDF viewer and the picture looks right on its page",
  },
}
