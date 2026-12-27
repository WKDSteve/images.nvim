-- TESTS/paste_link_chars_spec.lua — a name with `#` or a lone parenthesis still makes a link to that file.

---@param H table harness from TESTS/harness.lua
return function(H)
  local paste = require("images.paste")
  local resolve = require("images.resolve")

  H.eq(paste.encode_link("assets/shot (1).png"), "assets/shot%20(1).png", "a pair of parentheses stays")
  H.eq(paste.encode_link("assets/1)setup.png"), "assets/1%29setup.png", "a lone `)` would end the link")
  H.eq(paste.encode_link("assets/a(b.png"), "assets/a%28b.png", "a lone `(`")
  H.eq(paste.encode_link("assets/C#-1.png"), "assets/C%23-1.png", "`#` starts a fragment")
  H.eq(paste.encode_link("assets/50%#.png"), "assets/50%25%23.png", "a percent sign of such a name")

  H.tmpdir(function(dir)
    for _, name in ipairs({ "1) set up.png", "C#-1.png" }) do
      H.write(dir .. "/" .. name, "png")
      local link = "![](" .. paste.encode_link(name) .. ")"
      local found = resolve.markdown_links(link)[1]
      H.eq(found and found.target, paste.encode_link(name), "the whole target is the link's: " .. name)
      local path = resolve.to_path(dir .. "/" .. found.target, nil, true)
      H.eq(path and vim.fs.basename(path), name, "and it leads to the file")
    end
  end)
end
