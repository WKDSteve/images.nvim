-- TESTS/paste_selection_spec.lua — `:Image paste` over a visual selection: the
-- selected text is replaced by `![<text>](path)` instead of the link landing at
-- the selection's start. Fake capture (no clipboard), like paste_target_spec.

---@param H table harness from TESTS/harness.lua
return function(H)
  local paste = require("images.paste")
  require("images.config").setup({ paste = { confirm_create_dir = false } })

  ---@param lines string[]
  ---@return integer buf, string root
  local function make_buf(lines)
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, root .. "/doc.md")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_current_buf(buf)
    return buf, root
  end

  local function capture(out, cb)
    local fd = assert(io.open(out, "wb"))
    fd:write("x")
    fd:close()
    cb(true)
  end

  --- Select with real visual-mode keys, leave it (sets the marks), and paste.
  ---@param keys string normal-mode keys that make the selection
  ---@param lines string[]
  ---@return string[] result lines
  local function paste_over(keys, lines)
    local buf = make_buf(lines)
    vim.cmd("normal! gg0")
    vim.cmd("normal! " .. keys .. vim.api.nvim_replace_termcodes("<Esc>", true, true, true))
    paste.paste_with_name(buf, "shot.png", capture, nil, paste.visual_selection(buf))
    local res = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    return res
  end

  local r = paste_over("wwve", { "see the red fox now" })
  H.eq(r[1], "see the ![red](assets/shot.png) fox now", "charwise selection becomes the alt text and is replaced")

  r = paste_over("V", { "a whole line", "next" })
  H.eq(r[1], "![a whole line](assets/shot.png)", "linewise selection")
  H.eq(r[2], "next", "…leaves the following line alone")

  r = paste_over("vj$", { "first part", "  second part", "tail" })
  H.eq(r[1], "![first part second part](assets/shot.png)", "multi-line selection collapses to spaces")
  H.eq(#r, 2, "…and joins into one line")

  r = paste_over("vf]", { "[b] c" })
  H.ok(r[1]:find("![\\[b\\]](assets/shot.png)", 1, true) ~= nil, "brackets in the selection are escaped: " .. r[1])

  -- one character of several bytes at the end of the selection, and a line that holds a zero byte
  r = paste_over("vee", { "zwei Füß\0 x" })
  H.eq(r[1], "![zwei Füß](assets/shot.png)\0 x", "a selection beside a zero byte")

  -- The document changes while the picture is captured (a screenshot takes seconds).
  ---@param edit fun(buf: integer)
  ---@return string[]
  local function paste_with_edit(edit)
    local buf = make_buf({ "intro", "see the red fox now" })
    vim.cmd("normal! ggj0wwve" .. vim.api.nvim_replace_termcodes("<Esc>", true, true, true))
    paste.paste_with_name(buf, "shot.png", function(out, cb)
      edit(buf)
      capture(out, cb)
    end, nil, paste.visual_selection(buf))
    local res = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    return res
  end
  r = paste_with_edit(function(buf)
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "a line above", "and another" })
  end)
  H.eq(
    table.concat(r, "|"),
    "a line above|and another|intro|see the ![red](assets/shot.png) fox now",
    "the selection is followed when lines are added above it"
  )
  r = paste_with_edit(function(buf)
    vim.api.nvim_buf_set_text(buf, 1, 8, 1, 11, { "blue" })
  end)
  H.eq(table.concat(r, "|"), "intro|see the blue fox now", "text that was changed meanwhile is not replaced")

  -- No selection: the link goes at the cursor, empty alt text, as before.
  local buf = make_buf({ "abc" })
  vim.cmd("normal! gg0")
  paste.paste_with_name(buf, "shot.png", capture)
  H.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], "![](assets/shot.png)abc", "no selection: unchanged")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  -- `:5,7Image paste` after an earlier selection: the range is not the selection, the marks are stale.
  buf = make_buf({ "one", "two", "three", "four", "five", "six", "seven", "eight" })
  vim.cmd("normal! ggjVj" .. vim.api.nvim_replace_termcodes("<Esc>", true, true, true)) -- marks on lines 2-3
  H.ok(paste.range_is_selection(2, 3, buf), "the range of the marks is the selection")
  H.ok(not paste.range_is_selection(5, 7, buf), "a plain range with other lines than the marks is no selection")
  H.ok(not paste.range_is_selection(2, 7, buf), "same first line, other last line: no selection")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
  buf = make_buf({ "one" })
  H.ok(not paste.range_is_selection(1, 1, buf), "no marks at all: no selection")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end
