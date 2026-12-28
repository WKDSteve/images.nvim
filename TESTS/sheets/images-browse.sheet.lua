-- Feature images.browse (TESTS/sheets/features.lua): `:Image pickers cwd` lists every image below the working
-- directory and shows the one picked. Where filetree.nvim's file helper is built (a program beside the repository,
-- or $LIB_FS_HELPER_TEST) the listing runs in that program (lib.nvim.fs.fast, the start `testing perf` measures);
-- without it (the CI) images.browse walks the tree itself, with the same list. The picker is the list of
-- lib.nvim.pick (no pickers.nvim here, so lib.nvim's own draws it), used like a person would: the typed words and
-- <CR>. The child has no terminal that draws pictures, so the bytes for the terminal are counted.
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
        function _G.rows()
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            local buf = vim.api.nvim_win_get_buf(win)
            if vim.bo[buf].filetype == "lib-kit-picker-results" then
              local out = {}
              for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
                if vim.trim(line) ~= "" then out[#out + 1] = vim.trim(line) end
              end
              return out
            end
          end
          return {}
        end]],
      note = "a project with images in three folders (one excluded), the file helper where it is built",
    },
    { input = ":Image pickers cwd<CR>", note = ":Image pickers cwd" },
    { wait = [[#_G.rows() == 3 or _G.loud() ~= ""]], timeout = 15000, note = "the list is there" },
    {
      expect = [[_G.eq(_G.rows(), { "assets/hello.png", "assets/photo.png", "deep/er/inside.jpg" })]],
      note = "the three images, node_modules left out",
    },
    { wait = [[vim.api.nvim_get_mode().mode == "i"]], timeout = 5000, note = "the prompt takes the words" },
    { input = "hello", note = "typed words" },
    { wait = [[#_G.rows() == 1]], timeout = 5000, note = "narrowed to one" },
    { input = "<CR>", note = "chosen" },
    { wait = [[_G.sent > 0 or _G.loud() ~= ""]], timeout = 5000, note = "the picked one is shown" },
    { expect = [[_G.eq(_G.loud(), "")]], note = "nothing was said at warning level" },
    { lua = [[require("lib.nvim.fs.helper").stop()]], note = "the file helper ends with the editor" },
  },
}
