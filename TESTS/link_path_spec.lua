-- TESTS/link_path_spec.lua — which file a link, and which file a typed path, names.
--
-- Real files in a temporary project; no terminal and no program.

---@param H table harness from TESTS/harness.lua
return function(H)
  -- markdown.nvim brings its own resolver; what is checked here is the built-in one.
  if pcall(require, "markdown.util.path") then
    print("n/a  markdown.nvim is on the runtimepath and resolves links itself")
    return
  end
  local resolve = require("images.resolve")
  require("images.config").setup(nil)
  local cwd = vim.fn.getcwd()

  ---@param path string
  local function touch(path)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write("x")
    fd:close()
  end

  H.tmpdir(function(dir)
    dir = vim.fs.normalize(vim.uv.fs_realpath(dir) or dir)
    touch(dir .. "/assets/a.png")
    touch(dir .. "/docs/assets/a.png")
    touch(dir .. "/assets/only-root.png")
    vim.cmd.cd(vim.fn.fnameescape(dir))
    local ok, err = pcall(function()
      local buf = H.scratch({ "![a](assets/a.png)", "![r](assets/only-root.png)" })
      vim.api.nvim_buf_set_name(buf, dir .. "/docs/page.md")

      -- ── the same relative name beside the document and in the cwd ─────────
      vim.api.nvim_win_set_cursor(0, { 1, 6 })
      local target = resolve.under_cursor()
      H.eq(target and target.path, dir .. "/docs/assets/a.png", "a link means the file beside its document")
      H.eq(resolve.path_or_cursor(nil), dir .. "/docs/assets/a.png", "...also for replace, redact and the others")
      local found = require("images.scan").buffer(buf)
      H.eq(found[1].path, dir .. "/docs/assets/a.png", "...and for a scan of the buffer")
      H.eq(found[2].path, dir .. "/assets/only-root.png", "a file only the cwd holds is still found")

      -- ── a typed path is relative to the working directory ────────────────
      H.eq(resolve.path_or_cursor("assets/a.png"), dir .. "/assets/a.png", "`:Image replace assets/a.png` means the cwd's file")
    end)
    vim.cmd.cd(vim.fn.fnameescape(cwd))
    if not ok then error(err, 0) end
  end)
end
