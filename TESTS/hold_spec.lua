-- TESTS/hold_spec.lua -- a place that is remembered while a prompt is open: lost when its line was replaced or the file
-- was read again, not when the text around it moved it.

---@param H table harness from TESTS/harness.lua
return function(H)
  local api = vim.api
  local hold = require("images.hold")
  local shown = api.nvim_get_current_buf()
  local autoread = vim.o.autoread
  local file = vim.fn.tempname()

  local TEXT = { "one", "two", "three", "four" }

  ---@param change fun(buf: integer)
  ---@param to? integer[]
  ---@param text? string[]
  ---@return string place "lost", or the four numbers
  local function after(change, to, text)
    vim.fn.writefile(text or TEXT, file)
    vim.cmd("edit! " .. vim.fn.fnameescape(file))
    local buf = api.nvim_get_current_buf()
    local release = hold(buf, { 2, 0 }, to)
    change(buf)
    local at = release()
    H.eq(#api.nvim_buf_get_extmarks(buf, api.nvim_create_namespace("images.hold"), 0, -1, {}), 0, "no mark is left")
    return at and table.concat(at, " ") or "lost"
  end

  local function other_file()
    -- another size: noticed whatever the clock of the file system resolves
    vim.fn.writefile({ "new", "one", "two", "X", "three", "four" }, file)
  end
  local function set(first, last, lines)
    return function(buf)
      api.nvim_buf_set_lines(buf, first, last, false, lines)
    end
  end

  for name, to in pairs({ place = false, range = { 2, 5 } }) do
    to = to or nil
    H.eq(
      after(function()
        other_file()
        vim.cmd("edit!")
      end, to),
      "lost",
      name .. ": :edit! of a file that is another one by now"
    )
    H.eq(
      after(function()
        vim.o.autoread = true
        other_file()
        vim.cmd("checktime")
      end, to),
      "lost",
      name .. ": :checktime"
    )
    H.eq(after(set(2, 3, { "other" }), to), "lost", name .. ": line replaced")
    H.eq(after(set(2, 3, {}), to), "lost", name .. ": line deleted")
    H.eq(after(set(0, -1, { "q", "one", "two", "three", "four" }), to), "lost", name .. ": all replaced")
    H.eq(after(set(0, 0, { "above" }), to), to and "3 0 3 5" or "3 0 3 0", name .. ": moved along")
  end
  local blank = { "one", "two", "", "four" }
  H.eq(after(set(1, 2, {}), nil, blank), "1 0 1 0", "empty line: the line above is deleted")
  H.eq(after(set(2, 3, {}), nil, blank), "lost", "empty line: deleted")

  vim.o.autoread = autoread
  local buf = api.nvim_get_current_buf()
  api.nvim_win_set_buf(0, shown)
  if buf ~= shown then api.nvim_buf_delete(buf, { force = true }) end
  vim.fn.delete(file)
end
