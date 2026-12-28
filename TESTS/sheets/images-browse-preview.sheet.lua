-- `:Image pickers`: the preview window of the list shows the picture of the entry under the cursor, each one drawn
-- as the cursor comes to it and taken away for the next. The child has no terminal that draws pictures, so what one
-- would get is listed. No pickers.nvim here: the list is lib.nvim's own.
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
        local anchor = require("images.anchor")
        local draw = anchor.draw
        anchor.draw = function(win, ...)
          _G.preview_win = win
          return draw(win, ...)
        end]],
      note = "five images below the working directory",
    },
    { input = ":Image pickers cwd<CR>", note = ":Image pickers cwd" },
    { wait = [[_G.on_screen() == "a.png"]], timeout = 15000, note = "the first one is shown" },
    {
      expect = [[(function()
        local d, win = _G.draws[#_G.draws], _G.preview_win
        local pos = vim.api.nvim_win_get_position(win)
        return d.row > pos[1] and d.col > pos[2]
          and d.row + d.rows <= pos[1] + vim.api.nvim_win_get_height(win) + 2
          and d.col + d.cols <= pos[2] + vim.api.nvim_win_get_width(win) + 2
      end)()]],
      note = "in the preview window",
    },
    { input = "<Down>", note = "one down" },
    { wait = [[_G.on_screen() == "b.png"]], timeout = 5000, note = "the second one" },
    { input = "<Down>", note = "one down" },
    { wait = [[_G.on_screen() == "c.png"]], timeout = 5000, note = "the third one" },
    { input = "<Up>", note = "one up" },
    { wait = [[_G.on_screen() == "b.png"]], timeout = 5000, note = "the second one again" },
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
    { wait = [[_G.on_screen() == "nothing"]], timeout = 5000, note = "and the picture with it" },
    { expect = [[_G.eq(_G.loud(), "")]], note = "nothing was said at warning level" },
  },
  manual = {
    "In WezTerm: moving fast through :Image pickers, the preview keeps up without flicker",
  },
}
