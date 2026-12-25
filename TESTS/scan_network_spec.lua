-- TESTS/scan_network_spec.lua — reading the links of a document goes to no other computer: a list of its pictures looks up
-- no `//server/a.png` (on Windows that is a path in the network), and the search for unused images neither that nor an
-- address, for which it sends no request either.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  local remote = { enabled = true, allow_private_hosts = true }
  require("images.config").setup({ display = { assume_supported = true, terminal_probe = false, remote = remote } })

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local root = index.norm(vim.uv.fs_realpath(base) or base)
  H.write(root .. "/docs/assets/here.png", "x")
  H.write(root .. "/docs/assets/pic.png", "x")
  H.write(root .. "/docs/assets/left.png", "x")

  local went = {} -- every look at the file system, request and look-up that names the other computer; below `root` it is a name in a folder here
  local real = {}
  for _, name in ipairs({ "fs_stat", "fs_lstat", "fs_realpath", "fs_scandir", "fs_open", "getaddrinfo" }) do
    real[name] = vim.uv[name]
    vim.uv[name] = function(what, ...)
      -- the search has its paths in lower case on Windows
      local here = type(what) == "string" and vim.startswith(what:lower(), root:lower())
      -- the link as it is written (`%2F%2Ffar.example/...`) is a file name below the working directory: a drive is here
      here = here or type(what) == "string" and what:find("^%a:[/\\]") ~= nil
      if type(what) == "string" and what:find("far.example", 1, true) and not here then went[#went + 1] = name .. " " .. what end
      return real[name](what, ...)
    end
  end
  local system, notify, select = vim.system, vim.notify, vim.ui.select
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv)
    went[#went + 1] = table.concat(argv, " ")
    error("no program is started here")
  end
  vim.notify = function() end

  ---@param what string
  local function nowhere(what)
    vim.wait(20)
    H.eq(table.concat(went, "|"), "", what)
  end

  local ok, failure = pcall(function()
    local far = "![](//far.example/x/pic.png) ![](\\\\far.example\\x\\pic.png) ![](%2F%2Ffar.example/x/pic.png)"
    local url = "https://far.example/x/pic.png"
    H.write(root .. "/docs/doc.md", ("![](assets/here.png)\n%s\n![](%s) <img src='%s?a=1'>\n"):format(far, url, url))
    H.write(root .. "/docs/style.css", "a { background: url(" .. url .. ") }\n")
    local buf = vim.fn.bufadd(root .. "/docs/doc.md")
    vim.fn.bufload(buf)
    vim.api.nvim_set_current_buf(buf)

    -- ── lists ───────────────────────────────────────────────────────────────
    local scan = require("images.scan")
    local found, missing = scan.buffer(buf, nil, nil, { remote = true })
    nowhere("the links of a buffer")
    H.eq(#missing, 3, "a link to a server is unresolvable")
    H.eq(found[1] and found[1].path, root .. "/docs/assets/here.png")
    H.eq(found[2] and found[2].path, url, "an address is listed as one")
    H.eq(#scan.pictures(buf), 2)
    nowhere("the pictures of zen")
    H.eq(#require("images.browse").candidates("cwd", root .. "/docs/assets"), 4, "three files and the address")
    nowhere("the picker")
    local offered
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.ui.select = function(items)
      offered = items
    end
    require("images").list()
    nowhere(":Image list")
    H.eq(offered and #offered, 2)

    -- ── the search for unused images ────────────────────────────────────────
    local orphans, why = require("images.orphans").find(buf)
    H.eq(why, nil)
    H.eq(#orphans, 1, "pic.png is named in an address")
    H.eq(orphans[1] and orphans[1].rel, "left.png")
    nowhere("the search for unused images")
  end)
  for name, fn in pairs(real) do
    vim.uv[name] = fn
  end
  vim.system, vim.notify, vim.ui.select = system, notify, select
  H.ok(ok, tostring(failure))
  vim.fn.delete(base, "rf")
end
