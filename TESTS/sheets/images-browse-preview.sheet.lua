-- `:Image pickers` in the list of lib.nvim, which answers without pickers.nvim: the preview window shows the picture of
-- the entry under the cursor, each one drawn as the cursor comes to it and taken away for the next. The child has no
-- terminal that draws pictures, so what one would get is listed. Which image is picked: images.browse.
return {
  id = "images.browse-preview",
  title = "images.nvim: :Image pickers shows each image while the cursor moves through the list",
  engine = "rpc",
  requires = {
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)" },
  },
  sizes = { { rows = 40, cols = 140 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        require("lib.nvim.fs.helper").configure(false)
        _G.desk({ display = { assume_supported = true } })
        for _, name in ipairs({ "a", "b", "c" }) do
          assert(vim.uv.fs_copyfile(_G.desk_root .. "/assets/hello.png", _G.desk_root .. "/assets/" .. name .. ".png"))
        end
        _G.count_pictures()
        local terminal = require("images.terminal")
        local clear = terminal.clear
        terminal.clear = function()
          if terminal.is_showing() then _G.draws[#_G.draws + 1] = { file = "nothing" } end
          return clear()
        end
        -- the name of what the terminal shows by now
        function _G.on_screen()
          local last = _G.draws[#_G.draws]
          return last and vim.fs.basename(last.file) or "nothing"
        end
        -- the window with the rows, and the name in the row under the cursor
        function _G.results()
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "lib-kit-picker-results" then return win end
          end
        end
        function _G.current()
          local win = _G.results()
          if not win then return nil end
          local row = vim.api.nvim_win_get_cursor(win)[1]
          return vim.fs.basename(vim.trim(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), row - 1, row, false)[1]))
        end]],
      note = "five images below the working directory",
    },
    { keys = ":Image pickers cwd<CR>", note = ":Image pickers cwd" },
    { wait = [[_G.on_screen() == "a.png" and _G.current() == "a.png"]], timeout = 15000, note = "the first one is shown" },
    {
      expect = [[(function()
        local d, rows = _G.draws[#_G.draws], _G.results()
        local pos, height = vim.api.nvim_win_get_position(rows), vim.api.nvim_win_get_height(rows)
        return d.col > pos[2] + vim.api.nvim_win_get_width(rows)
          and d.row > pos[1] and d.row + d.rows <= pos[1] + height + 2
          and d.col + d.cols <= vim.o.columns
      end)()]],
      note = "in the preview window, beside the rows",
    },
    { input = "<Down>", note = "one down" },
    { wait = [[_G.on_screen() == "b.png" and _G.current() == "b.png"]], timeout = 5000, note = "the second one" },
    { input = "<Down>", note = "one down" },
    { wait = [[_G.on_screen() == "c.png" and _G.current() == "c.png"]], timeout = 5000, note = "the third one" },
    { input = "<Up>", note = "one up" },
    { wait = [[_G.on_screen() == "b.png" and _G.current() == "b.png"]], timeout = 5000, note = "the second one again" },
    {
      expect = [[(function()
        for i = 2, #_G.draws do
          if _G.draws[i].file ~= "nothing" and _G.draws[i - 1].file ~= "nothing" then return false end
        end
        return true
      end)()]],
      note = "each picture was taken away before the next was drawn",
    },
    { input = "<Esc><Esc>", note = "<Esc> until the list closes" },
    { wait = [[_G.results() == nil and _G.on_screen() == "nothing"]], timeout = 5000, note = "and the picture with it" },
    { expect = [[_G.eq(_G.loud(), "")]], note = "nothing was said at warning level" },
  },
  manual = {
    "In WezTerm with pickers.nvim on snacks: moving fast through :Image pickers, the preview keeps up without flicker",
  },
}
