-- TESTS/pdf_page_cache_spec.lua — a PDF page that is being rendered.
--
-- pdfport.nvim is replaced by a function that writes the picture in two steps, as pdftoppm does.

---@param H table harness from TESTS/harness.lua
return function(H)
  local pdf = require("images.pdf")
  require("images.config").setup(nil)

  ---@param path string
  ---@param text string
  local function write(path, text)
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end
  ---@param path string|nil
  ---@return string|nil
  local function read(path)
    local fd = path and io.open(path, "rb")
    if not fd then return nil end
    local text = fd:read("*a")
    fd:close()
    return text
  end

  local real_pdfport, real_available = package.loaded["pdfport"], pdf.available
  pdf.available = function()
    return true
  end
  local finish ---@type fun()
  local throws = false
  package.loaded["pdfport"] = {
    render_page = function(_, _, opts, callback)
      if throws then error("no process") end
      write(opts.output_path, "half")
      finish = function()
        write(opts.output_path, "complete")
        callback(opts.output_path, nil)
      end
    end,
  }

  H.tmpdir(function(dir)
    local passed, failure = pcall(function()
      write(dir .. "/report.pdf", "%PDF")
      local answers = {}
      local function ask(name, opts)
        pdf.page_png(dir .. "/report.pdf", opts, function(png, err)
          answers[name] = read(png) or err or "nothing"
        end)
      end

      ask("first")
      ask("second")
      H.eq(answers.second, nil, "a page that is still being written is waited for, not shown half")
      finish()
      H.eq(answers.first, "complete", "the first caller gets the page")
      H.eq(answers.second, "complete", "...and the second")
      ask("third")
      H.eq(answers.third, "complete", "...and a later one, from the cache")
      H.eq(#vim.fn.glob(vim.fn.stdpath("cache") .. "/images.nvim/pdf/*.tmp*", true, true), 0, "no temporary file is left")

      -- a renderer that throws answers with the reason, and the page can be asked for again
      throws = true
      ask("broken", { page = 2 })
      H.contains(answers.broken or "", "no process", "the reason arrives")
      throws = false
      ask("again", { page = 2 })
      finish()
      H.eq(answers.again, "complete", "the next request renders")
    end)
    package.loaded["pdfport"], pdf.available = real_pdfport, real_available
    if not passed then error(failure, 0) end
  end)
end
