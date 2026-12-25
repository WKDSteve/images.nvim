-- TESTS/pdf_shared_spec.lua -- callers of one page render share it through `lib.nvim.async.shared`.
--
-- pdfport.nvim is a stub: no process is started.

---@param H table harness from TESTS/harness.lua
return function(H)
  local pdf = require("images.pdf")
  require("images.config").setup(nil)
  local async = require("lib.nvim.async")

  local real_pdfport, real_available = package.loaded["pdfport"], pdf.available
  local real_shared, real_schedule = async.shared, vim.schedule
  pdf.available = function()
    return true
  end
  local renders, finish = 0, nil
  package.loaded["pdfport"] = {
    render_page = function(_, _, opts, callback)
      renders = renders + 1
      finish = function()
        local fd = assert(io.open(opts.output_path, "wb"))
        fd:write("png")
        fd:close()
        callback(opts.output_path, nil)
      end
    end,
  }
  local keys = {}
  async.shared = function(key, ...)
    keys[#keys + 1] = key
    return real_shared(key, ...)
  end

  H.tmpdir(function(dir)
    local passed, failure = pcall(function()
      local fd = assert(io.open(dir .. "/shared.pdf", "wb"))
      fd:write("%PDF")
      fd:close()

      local answered
      pdf.page_png(dir .. "/shared.pdf", nil, function()
        error("first caller is broken")
      end)
      pdf.page_png(dir .. "/shared.pdf", nil, function(png)
        answered = png
      end)
      H.eq(#keys, 2, "both callers go through the shared helper")
      H.eq(keys[1], keys[2], "with one key for one page")
      H.contains(keys[1], "images.nvim:pdf:", "the key names the plugin, keys are global")
      H.eq(renders, 1, "one render")

      local later = {}
      vim.schedule = function(fn)
        later[#later + 1] = fn
      end
      finish()
      vim.schedule = real_schedule
      H.ok(answered, "a caller that raises does not take the answer from the next")
      local messages = {}
      for _, fn in ipairs(later) do
        local ok, err = pcall(fn)
        if not ok then messages[#messages + 1] = tostring(err) end
      end
      H.eq(#messages, 1, "its error is raised once, on the main loop")
      H.contains(messages[1], "first caller is broken")
    end)
    package.loaded["pdfport"], pdf.available = real_pdfport, real_available
    async.shared, vim.schedule = real_shared, real_schedule
    if not passed then error(failure, 0) end
  end)
end
