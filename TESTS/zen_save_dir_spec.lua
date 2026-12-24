-- TESTS/zen_save_dir_spec.lua — `display.zen.save.dir`: the folder's name is taken literally.

return function(H)
  local zen = require("images.zen")
  local rect = { x = 1, y = 2, w = 3, h = 4 }
  local names = { "x`mkdir marker`", "it's $(mkdir marker)", "app [old]", "{a,b}", "%", "#", "with space", "Ünal" }
  if vim.fn.has("win32") == 0 then vim.list_extend(names, { 'say "hi"', "a*b?" }) end

  H.tmpdir(function(dir)
    local cwd = vim.uv.cwd()
    local saved = vim.env.IMAGES_SPEC_DIR
    vim.env.IMAGES_SPEC_DIR = dir
    vim.cmd.cd({ dir, magic = { file = false, bar = false } })
    local ok, err = pcall(function()
      for _, name in ipairs(names) do
        vim.fn.mkdir(dir .. "/" .. name, "p")
        local want = dir .. "/" .. name .. "/a.crop-1-2-3x4.png"
        H.eq(zen.save_target(dir .. "/a.jpg", rect, dir .. "/" .. name), want, vim.inspect(name) .. " as an absolute folder")
        H.eq(zen.save_target(dir .. "/a.jpg", rect, name), want, vim.inspect(name) .. " next to the original")
        H.eq(zen.save_target(dir .. "/a.jpg", rect, "$IMAGES_SPEC_DIR/" .. name), want, vim.inspect(name) .. " below a variable")
      end
      H.eq(vim.uv.fs_stat(dir .. "/marker"), nil, "no name was run as a command")
      H.eq(
        zen.save_target(dir .. "/a.jpg", rect, "~/shots"),
        vim.fs.normalize(vim.uv.os_homedir()) .. "/shots/a.crop-1-2-3x4.png",
        "a leading ~ is the home folder"
      )
    end)
    vim.cmd.cd({ cwd, magic = { file = false, bar = false } })
    vim.env.IMAGES_SPEC_DIR = saved
    if not ok then error(err, 0) end
  end)
end
