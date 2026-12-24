-- TESTS/orphans_windows_spec.lua — the spellings Windows has for one file: another case, another case of the drive
-- letter, the short name (`ALONGF~1.PNG`), a folder reached through a junction. Real files, real junctions.

---@param H table harness from TESTS/harness.lua
return function(H)
  if vim.fn.has("win32") == 0 then
    print("n/a  Windows only")
    return
  end
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  H.tmpdir(function(base)
    base = index.norm(vim.uv.fs_realpath(base) or base)
    local count = 0
    ---@param label string
    ---@param build fun(root: string): string|nil  may name another way to the project
    ---@param expected string
    local function finds(label, build, expected)
      count = count + 1
      local root = base .. "/" .. count
      H.write(root .. "/.git/HEAD", "ref: refs/heads/main\n")
      H.write(root .. "/docs/note.md", "nothing\n")
      H.write(root .. "/docs/assets/left.png", "x")
      H.write(root .. "/docs/assets/A long name Ä.png", "x")
      local result = index.scan_sync(build(root) or root)
      local names = {}
      for path in pairs(result.orphans) do
        names[#names + 1] = vim.fs.basename(path)
      end
      table.sort(names)
      H.eq(result.reason, nil, label)
      H.eq(table.concat(names, "|"), expected, label)
    end
    local function small_drive(path)
      return (path:gsub("^%a", string.lower))
    end

    finds("nothing links it", function() end, "A long name Ä.png|left.png")
    finds("another case", function(root)
      H.write(root .. "/docs/a.md", "![](<ASSETS/a LONG name ä.PNG>)\n")
    end, "left.png")
    finds("a small drive letter in the link", function(root)
      H.write(root .. "/docs/a.md", ("![](<%s/docs/assets/A long name Ä.png>)\n"):format(small_drive(root)))
    end, "left.png")
    finds("... and in the project", function(root)
      H.write(root .. "/docs/a.md", ("![](<%s/docs/assets/A long name Ä.png>)\n"):format(root))
      return small_drive(root)
    end, "left.png")
    finds("the project through a junction", function(root)
      H.write(root .. "/docs/a.md", ("![](<%s/docs/assets/A long name Ä.png>)\n"):format(root))
      H.ok(vim.uv.fs_symlink(root, root .. "-j", { junction = true }), "a junction")
      return root .. "-j"
    end, "left.png")
    finds("the image through a junction", function(root)
      H.write(root .. "/a.md", "![](<PICS/a long name ä.png>) ![](pics/left.png)\n")
      H.ok(vim.uv.fs_symlink(root .. "/docs/assets", root .. "/Pics", { junction = true }), "a junction")
    end, "")

    -- a volume may have no short names
    H.write(base .. "/a long name.png", "x")
    if not vim.uv.fs_stat(base .. "/ALONGN~1.PNG") then
      print("n/a  no short names on this volume")
      return
    end
    finds("the short name", function(root)
      H.write(root .. "/docs/a.md", "![](assets/ALONGN~1.PNG)\n")
    end, "left.png")
  end)
end
