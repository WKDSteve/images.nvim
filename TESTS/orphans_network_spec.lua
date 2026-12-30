-- TESTS/orphans_network_spec.lua — a project on another computer (`//server/share`) is refused, and that is said; a link
-- to another computer (`//cdn.example.org/a.png`) is never looked up, on Windows that would go to the network.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local root = index.norm(vim.uv.fs_realpath(base) or base)
  H.write(root .. "/docs/doc.md", "nothing\n")
  H.write(root .. "/docs/assets/pic.png", "x")
  H.write(root .. "/docs/assets/left.png", "x")

  -- every look at the file system that names another computer, as it is or with one slash lost
  local looked = {}
  local real = {}
  for _, name in ipairs({ "fs_stat", "fs_lstat", "fs_realpath", "fs_scandir", "fs_open" }) do
    real[name] = vim.uv[name]
    vim.uv[name] = function(path, ...)
      if type(path) == "string" and (path:find("^[/\\][/\\]") or path:find("^/far%.example")) then looked[#looked + 1] = path end
      return real[name](path, ...)
    end
  end
  local get_name, notify = vim.api.nvim_buf_get_name, vim.notify
  local said = {}

  local ok, failure = pcall(function()
    -- ── links ───────────────────────────────────────────────────────────────
    for rel, text in pairs({
      ["page.html"] = '<img src="//far.example/x/pic.png">\n',
      ["set.html"] = '<img srcset="//far.example/x/pic.png 2x">\n',
      ["style.css"] = "a { background: url(//far.example/x/pic.png) }\n",
      ["inline.html"] = "<p style='background: url(//far.example/x/pic.png)'>\n",
      ["note.md"] = "![](//far.example/x/pic.png)\n",
      ["back.md"] = "![](\\\\far.example\\x\\pic.png)\n",
      ["encoded.md"] = "![](%2F%2Ffar.example/x/pic.png)\n",
      ["take.md"] = '{{< include //far.example/x/part.md >}} <a href="//far.example/x/pic.png">\n',
    }) do
      H.write(root .. "/docs/" .. rel, text)
      index.clear_cache(root)
      local result = index.scan_sync(root)
      H.eq(result.reason, nil, rel)
      H.eq(table.concat(looked, "|"), "", rel .. ": nothing is looked up")
      H.eq(vim.tbl_count(result.orphans), 1, rel .. ": the name counts")
      H.ok(result.orphans[root .. "/docs/assets/left.png"], rel)
      vim.uv.fs_unlink(root .. "/docs/" .. rel)
    end

    -- the open document, whose links are resolved as for display
    local buf = vim.fn.bufadd(root .. "/docs/doc.md")
    vim.fn.bufload(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![](//far.example/x/pic.png) ![](%2F%2Ffar.example/x/pic.png)" })
    local orphans, why = require("images.orphans").find(buf)
    H.eq(why, nil)
    H.eq(#orphans, 1)
    H.eq(table.concat(looked, "|"), "", "in the open document")

    -- ── a project there ─────────────────────────────────────────────────────
    local reason = "network paths are not supported: //far.example/share"
    local result = index.scan_sync("//far.example/share")
    H.eq(result.partial, true)
    H.eq(result.reason, reason)
    for _, name in ipairs({ "//far.example/share/doc.md", "\\\\far.example\\share\\doc.md" }) do
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.api.nvim_buf_get_name = function(of)
        return of == buf and name or get_name(of)
      end
      orphans, why = require("images.orphans").find(buf)
      H.eq(#orphans, 0, name)
      H.eq(why, reason, name)
      -- on Windows Neovim 0.13 answers the top of a share with a slash at its end
      local dirname = vim.fs.dirname
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.fs.dirname = function()
        return "//far.example/share/"
      end
      local _, said_why, folder = require("images.orphans").find(buf)
      vim.fs.dirname = dirname
      H.eq(said_why, reason, name .. ": without that slash")
      H.eq(folder, "//far.example/share", name .. ": the folder, too")
    end
    vim.api.nvim_buf_get_name = get_name
    vim.api.nvim_buf_delete(buf, { force = true })

    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(message)
      said[#said + 1] = message
    end
    local tree = require("images.integrations.tree")
    local roots = tree.roots
    tree.roots = function()
      return { "//far.example/share" }, false
    end
    tree.rescan(true)
    vim.wait(5000, function()
      return said[1] ~= nil
    end, 1)
    tree.roots = roots
    H.eq(said[1], "images.nvim: unused images are not marked, " .. reason, "the tree says it too")
    H.eq(table.concat(looked, "|"), "", "and nothing was looked up")
  end)
  for name, fn in pairs(real) do
    vim.uv[name] = fn
  end
  vim.api.nvim_buf_get_name, vim.notify = get_name, notify
  H.ok(ok, tostring(failure))

  vim.fn.delete(base, "rf")
end
