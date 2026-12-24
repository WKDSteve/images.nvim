-- TESTS/orphans_editions_spec.lua — `icon@2x.png` is in use when `icon.png` beside it is, and only then.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local root = index.norm(vim.uv.fs_realpath(base) or base)
  ---@param text string  what the document holds
  ---@param images string[]
  ---@param expected string
  ---@param label string
  local function finds(text, images, expected, label)
    vim.fn.delete(root .. "/docs", "rf")
    H.write(root .. "/docs/doc.md", text .. "\n")
    for _, name in ipairs(images) do
      H.write(root .. "/docs/assets/" .. name, "x")
    end
    index.clear_cache(root)
    local result = index.scan_sync(root)
    H.eq(result.reason, nil, label)
    H.eq(result.images, #images, label .. ": images judged")
    local out = {}
    for path in pairs(result.orphans) do
      out[#out + 1] = path:sub(#root + #"/docs/assets/" + 1)
    end
    table.sort(out)
    H.eq(table.concat(out, "|"), expected, label)
  end
  local all = { "icon.png", "icon@1.5x.png", "icon@2x.png", "icon@3x.png" }
  local none = "icon.png|icon@1.5x.png|icon@2x.png|icon@3x.png"

  finds("nothing", all, none, "the file itself is not in use")
  finds("![](assets/icon.png)", all, "", "by a link")
  finds("![[icon.png]]", all, "", "by an embed")
  finds("see icon.png", all, "", "by its name in the text")
  finds("![](assets/icon)", all, "", "by a link without the extension")
  finds("![](assets/icon@2x.png)", all, "icon.png|icon@1.5x.png|icon@3x.png", "one edition says nothing about the others")

  finds("nothing", { "icon@2x.png" }, "icon@2x.png", "alone, and nothing links it")
  finds("![](assets/icon.png)", { "icon@2x.png" }, "", "a link to the file that is not there may mean the edition")
  finds("![](assets/icon.png)", { "icon.png", "icon@2x.jpg" }, "icon@2x.jpg", "of another extension")
  finds(
    "![](assets/icon.png)",
    { "icon.png", "icon@2.png", "icon@x.png", "a@2x.png" },
    "a@2x.png|icon@2.png|icon@x.png",
    "other names"
  )
  H.write(root .. "/other/icon.png", "x")
  finds("![](../other/icon.png)", { "icon@2x.png" }, "icon@2x.png", "of a file in another folder")

  vim.fn.delete(base, "rf")
end
