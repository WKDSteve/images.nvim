-- TESTS/paste_space_spec.lua — a pasted link whose path holds a space: written `%20`, and read back.

---@param H table harness from TESTS/harness.lua
return function(H)
  local paste = require("images.paste")
  local config = require("images.config")
  local resolve = require("images.resolve")

  H.eq(paste.encode_link("assets/shot.png"), "assets/shot.png")
  H.eq(paste.encode_link("assets/my shot.png"), "assets/my%20shot.png")
  H.eq(paste.encode_link("assets/my%20shot.png"), "assets/my%20shot.png", "encoded already: not twice")
  H.eq(paste.encode_link("50% off.png"), "50%25%20off.png", "a percent sign of the name")
  H.eq(paste.encode_link("a%20b c.png"), "a%2520b%20c.png", "a name that looks encoded and holds a space")

  local root = vim.fn.tempname()
  vim.fn.mkdir(root .. "/my notes", "p")
  local buf = vim.fn.bufadd(root .. "/my notes/the doc.md")
  vim.fn.bufload(buf)
  vim.api.nvim_set_current_buf(buf)

  -- no clipboard: the capture is a file written here
  local function capture(out, cb)
    H.write(out, "png")
    cb(true)
  end
  ---@param opts table paste options
  ---@param name string|nil
  ---@param mode string|nil
  ---@return string line
  local function pasted(opts, name, mode)
    opts.link_cursor = { startinsert = false }
    config.setup({ paste = opts })
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    paste.paste_with_name(buf, name, capture, mode)
    vim.wait(5000, function()
      return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] ~= ""
    end, 5)
    return vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]
  end
  ---@param line string
  ---@param file string relative to the document
  local function reads(line, file)
    local link = resolve.links_in_line(line, 1)[1]
    local path = link and resolve.to_path(link.target, buf)
    H.ok(path, "the link is read back: " .. line)
    H.eq(vim.uv.fs_realpath(path or ""), vim.uv.fs_realpath(root .. "/my notes/" .. file), line)
  end

  local line = pasted({ dir = "my img" })
  H.ok(line:match("^!%[%]%(my%%20img/the%%20doc%-%d+%.png%)$"), "the name of the document holds a space: " .. line)
  reads(line, (line:match("%((.*)%)"):gsub("%%20", " ")))
  line = pasted({ dir = "my img" }, "one two.png")
  H.eq(line, "![](my%20img/one%20two.png)")
  reads(line, "my img/one two.png")
  line = pasted({ dir = "assets" }, "a%20b.png")
  H.eq(line, "![](assets/a%20b.png)", "a name that is encoded already")
  reads(line, "assets/a%20b.png")
  line = pasted({ dir = "assets" }, "a%20b c.png")
  reads(line, "assets/a%20b c.png")
  line = pasted({ dir = "assets" }, "50% off.png")
  reads(line, "assets/50% off.png")
  line = pasted({ dir = "assets" }, "one two.png", "absolute")
  H.contains(line, "/my%20notes/assets/one%20two.png)", "an absolute path")
  reads(line, "assets/one two.png")
  H.eq(
    pasted({ dir = "assets" }, "one two.png", "/my%20site/new img"),
    "![](/my%20site/new%20img/assets/one%20two.png)",
    "a prefix that is encoded already is not encoded twice"
  )
  H.eq(
    pasted({ dir = "assets", link_template = '<img src="%s">' }, "one two.png"),
    '<img src="assets/one%20two.png">',
    "an HTML attribute is a URL"
  )
  H.eq(pasted({ dir = "assets", link_template = "![[%s]]" }, "one two.png"), "![[assets/one two.png]]", "a wiki link is not")
  H.eq(
    pasted({ dir = "assets", link_template = "\\includegraphics[width=5cm]{%s}" }, "one two.png"),
    "\\includegraphics[width=5cm]{assets/one two.png}",
    "nor is LaTeX"
  )

  -- the image just pasted is no orphan
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { pasted({ dir = "assets" }, "new one.png") })
  for _, orphan in ipairs(require("images.orphans").find(buf)) do
    H.ok(orphan.rel ~= "new one.png", "linked by the paste")
  end

  config.setup(nil)
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete(root, "rf")
end
