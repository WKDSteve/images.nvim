-- Feature images.browse (TESTS/sheets/features.lua): `:Image pickers cwd` lists every image below the working
-- directory and shows the one picked. Where filetree.nvim's file helper is built (a program beside the repository,
-- or $LIB_FS_HELPER_TEST) the listing runs in that program (lib.nvim.fs.fast, the start `testing perf` measures);
-- without it (the CI) images.browse walks the tree itself, with the same list. The list is the one of lib.nvim (no
-- pickers.nvim here), and the sheet chooses in it with the keys of a person; the child has no terminal that draws
-- pictures, so what one would get is listed.
return {
  id = "images.browse",
  feature = "images.browse",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: :Image pickers cwd lists the images below the working directory and shows the one picked",
  engine = "rpc",
  requires = { { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" } },
  sizes = { { rows = 24, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        local helper = require("lib.nvim.fs.helper")
        local program = vim.env.LIB_FS_HELPER_TEST
        local filetree = (vim.g.images_sheets_deps or {})["filetree.nvim"]
        if (not program or program == "") and type(filetree) == "string" then
          program = filetree .. "/helper/target/release/" .. helper.binary_name()
        end
        _G.helper_used = program ~= nil and vim.fn.executable(program) == 1
        helper.configure(_G.helper_used and program or false)
        _G.desk({ display = { assume_supported = true } })
        _G.write(_G.desk_root, "deep/er/inside.jpg", { "not really a jpeg" })
        _G.write(_G.desk_root, "node_modules/pkg/logo.png")
        _G.count_pictures()
        -- the rows of the list
        function _G.offered()
          local rows = {}
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            local buf = vim.api.nvim_win_get_buf(win)
            if vim.bo[buf].filetype == "lib-kit-picker-results" then
              rows = vim.tbl_map(vim.trim, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
            end
          end
          return rows
        end]],
      note = "a project with images in three folders (one excluded), the file helper where it is built",
    },
    { keys = ":Image pickers cwd<CR>", note = ":Image pickers cwd" },
    { wait = [[#_G.offered() > 0 or _G.loud() ~= ""]], timeout = 15000, note = "the list is there" },
    {
      expect = [[_G.eq(_G.offered(), { "assets/hello.png", "assets/photo.png", "deep/er/inside.jpg" })]],
      note = "the three images, node_modules left out",
    },
    { input = "hello", note = "a part of its name" },
    { wait = [[#_G.offered() == 1]], timeout = 5000, note = "one is left" },
    { lua = [[_G.draws = {}]], note = "what the preview has shown does not count" },
    { input = "<CR>", note = "<CR>" },
    {
      wait = [[#_G.floats() == 0 and #_G.draws > 0 or _G.loud() ~= ""]],
      timeout = 5000,
      note = "the list is gone and the picked one is shown",
    },
    { expect = [[_G.eq(vim.fs.basename(_G.draws[#_G.draws].file), "hello.png")]], note = "it is the one picked" },
    { expect = [[_G.eq(_G.loud(), "")]], note = "nothing was said at warning level" },
    { lua = [[require("lib.nvim.fs.helper").stop()]], note = "the file helper ends with the editor" },
  },
}
