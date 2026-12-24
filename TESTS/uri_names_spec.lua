-- TESTS/uri_names_spec.lua — nothing here calls one of the six `vim.uri_*()` functions, which Neovim 0.13
-- deprecated for `vim.uri.*()`. `lib.nvim.uri` takes the name the running Neovim has.

local OLD = { "uri_decode", "uri_encode", "uri_from_bufnr", "uri_from_fname", "uri_to_bufnr", "uri_to_fname" }

---@param H table harness from TESTS/harness.lua
return function(H)
  -- ── in the source ────────────────────────────────────────────────────────
  local root = vim.fs.normalize(vim.fn.getcwd())
  local except = { ["TESTS/uri_names_spec.lua"] = true }
  for dir, least in pairs({ lua = 50, TESTS = 50 }) do
    local found, files = {}, 0
    for name, kind in vim.fs.dir(root .. "/" .. dir, { depth = 20 }) do
      local file = dir .. "/" .. name
      if kind == "file" and name:sub(-4) == ".lua" and not except[file] then
        files = files + 1
        for lnum, line in ipairs(vim.fn.readfile(root .. "/" .. file)) do
          local code = line:gsub("%-%-.*$", "")
          for _, old in ipairs(OLD) do
            if code:find("vim." .. old, 1, true) then found[#found + 1] = file .. ":" .. lnum end
          end
        end
      end
    end
    H.ok(files >= least, dir .. " was read: " .. files)
    H.eq(table.concat(found, " "), "", "calls of a deprecated name")
  end

  -- ── as on Neovim 0.13: the old ones raise, the new ones are there ────────
  local saved, uri_before = {}, rawget(vim, "uri")
  for _, old in ipairs(OLD) do
    saved[old] = vim[old]
  end
  local new = vim.uri or {} -- nil before 0.13
  local decode, encode = new.decode or saved.uri_decode, new.encode or saved.uri_encode
  for _, old in ipairs(OLD) do
    vim[old] = function()
      error("vim." .. old .. " is deprecated", 2)
    end
  end
  vim.uri = { decode = decode, encode = encode }
  local ok, err = pcall(function()
    local index = require("images.orphan_index")
    H.eq(table.concat(index.wiki_names_in_line("![[d/a%20b.png]]"), "|"), "a%20b.png|a b.png")
    require("images.config").setup(nil)
    H.tmpdir(function(dir)
      H.write(dir .. "/a.png", "x")
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(buf, dir .. "/notes.md")
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![a](a.png)" })
      H.eq(#require("images.scan").buffer(buf, nil, nil, { here = true }), 1, "the picture of the buffer")
      vim.api.nvim_buf_delete(buf, { force = true })
    end)
  end)
  vim.uri = uri_before
  for old, fn in pairs(saved) do
    vim[old] = fn
  end
  H.ok(ok, err)
end
