-- TESTS/paste_alt_bracket_spec.lua — a typed alt text with a lone bracket does not break the link.

---@param H table harness from TESTS/harness.lua
return function(H)
  local paste = require("images.paste")
  local config = require("images.config")
  local dialog = require("lib.nvim.ui.dialog")
  local real_input = dialog.input

  H.tmpdir(function(root)
    local buf = vim.fn.bufadd(root .. "/doc.md")
    vim.fn.bufload(buf)
    vim.api.nvim_set_current_buf(buf)

    ---@param alt string what is typed into the dialog
    ---@return string line
    local function pasted(alt)
      dialog.input = function(_, cb)
        cb(alt)
      end
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      paste.paste_with_name(buf, "shot.png", function(out, cb)
        H.write(out, "png")
        cb(true)
      end)
      vim.wait(5000, function()
        return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] ~= ""
      end, 5)
      return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
    end

    config.setup({ paste = { dir = "", ask_alt_text = true, link_cursor = { startinsert = false } } })
    H.eq(pasted("see [1]"), "![see [1]](shot.png)", "a pair of brackets stays")
    H.eq(pasted("a](b"), "![a\\](b](shot.png)", "a lone `]` is escaped")
    H.eq(pasted("a\\](b"), "![a\\](b](shot.png)", "one already escaped is left as it is")
  end)
  dialog.input = real_input
end
