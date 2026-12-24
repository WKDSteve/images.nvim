-- TESTS/ocr_buffer_spec.lua — where `:Image ocr` puts the text of an image.
--
-- The recognition itself is replaced; only the buffers are looked at.

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, ocr = require("images"), require("images.ocr")
  require("images.config").setup(nil)
  local real_run = ocr.run
  local round = 1
  ---@diagnostic disable-next-line: duplicate-set-field
  ocr.run = function(file, _, on_done)
    on_done(("text of %s, round %d"):format(vim.fs.basename(vim.fs.dirname(file)), round))
    return true
  end

  ---@return string[] the text of every OCR buffer, sorted
  local function texts()
    local out = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.startswith(vim.api.nvim_buf_get_name(buf), "images://ocr/") then
        out[#out + 1] = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), " ")
      end
    end
    table.sort(out)
    return out
  end

  H.tmpdir(function(dir)
    local passed, failure = pcall(function()
      for _, sub in ipairs({ "a", "b" }) do
        vim.fn.mkdir(dir .. "/" .. sub, "p")
        local fd = assert(io.open(dir .. "/" .. sub .. "/shot.png", "wb"))
        fd:write("x")
        fd:close()
        images.ocr(dir .. "/" .. sub .. "/shot.png")
      end
      H.eq(table.concat(texts(), "|"), "text of a, round 1|text of b, round 1", "two images of one name keep their own text")

      round = 2
      images.ocr(dir .. "/a/shot.png")
      H.eq(table.concat(texts(), "|"), "text of a, round 2|text of b, round 1", "the same image again replaces its text")
    end)
    ocr.run = real_run
    vim.cmd("silent! only!")
    if not passed then error(failure, 0) end
  end)
end
