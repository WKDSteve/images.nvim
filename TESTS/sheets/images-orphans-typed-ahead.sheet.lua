-- Feature images.tree-orphan-delete (TESTS/sheets/features.lua): keys typed while the editor is busy looking for the
-- documents that link an image answer no question about it. The end of the search is made slow on purpose (`uv.sleep`, in which
-- the editor takes in no key, as in a real one); the keys are real ones from outside. `l<CR>` moves to Yes and
-- confirms, `y` is the letter of that button.
return {
  id = "images.orphans-typed-ahead",
  feature = "images.tree-orphan-delete",
  title = "images.nvim: keys typed before the question about an unused image is shown do not answer it",
  task = "images.nvim/abnahme-orphan-images-in-the-own-tree",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  requires = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua").add_deps()]],
      reason = "filetree.nvim or ui.nvim is not beside this repository",
    },
  },
  steps = {
    {
      lua = [[
        dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.boot({ trash = "none" })
        -- a child without a screen of its own: somebody is there to answer
        vim.api.nvim_list_uis = function() return { {} } end
        -- long enough for a slow machine to type into
        _G.GRACE = 3000
        require("lib.nvim.ui.kit.confirm").ASK_HOTKEY_GRACE_MS = _G.GRACE
        local index = require("images.orphan_index")
        local scan = index.scan
        -- the last bit of the search says that it runs (`_G.typing`), and once the sheet knows, it takes in nothing for
        -- a while: the keys the sheet sends next arrive while the editor is busy
        index.scan = function(root, on_done, opts)
          return scan(root, function(result)
            if _G.slow then
              _G.slow, _G.searching = false, true
              vim.wait(5000, function() return not _G.searching end, 1)
              vim.uv.sleep(700)
            end
            on_done(result)
          end, opts)
        end
        function _G.typing()
          local running = _G.searching
          _G.searching = false
          return running == true
        end
        _G.unused = _G.site .. "/docs/assets/unused.png"
        function _G.asks(text)
          local shown = _G.float_text():find(text, 1, true) ~= nil
          if shown and not _G.shown_at then _G.shown_at = vim.uv.now() end
          return shown
        end
      ]],
      note = "the project site, the own tree without its trash feature, a search that takes a while",
    },
    { lua = [[_G.on(_G.site, "docs/assets/unused.png")]] },
    { wait = [[_G.row_has(_G.unused, "orphan")]], timeout = 10000, note = "the image nobody links has its badge" },

    -- in the tree
    { lua = [[_G.right_click(_G.unused)]] },
    { wait = [[#_G.floats() > 0]], timeout = 5000, note = "the context menu is open" },
    { expect = [[_G.menu_on("Delete this unreferenced image")]] },
    { lua = [[_G.slow = true]] },
    { input = "<CR>", note = "pick the entry" },
    { wait = [[_G.typing()]], timeout = 5000, note = "the editor searches" },
    { input = "l<CR>", note = "typed meanwhile: Yes, if the question took it" },
    { wait = [[_G.asks("Move this image to the trash")]], timeout = 10000, note = "the question is there" },
    { input = "y", note = "the letter of Yes, right when it appears" },
    { lua = [[_G.settled = vim.uv.now() + 300]] },
    { wait = [[vim.uv.now() > _G.settled]], timeout = 5000 },
    { expect = [[_G.asks("Move this image to the trash")]], note = "the question is still open" },
    { expect = [[_G.exists(_G.unused)]], note = "and the image is there" },
    { wait = [[vim.uv.now() > _G.shown_at + _G.GRACE + 100]], timeout = 10000 },
    { keys = "n", note = "a key typed after that is an answer" },
    { wait = [[#_G.floats() == 0]], timeout = 5000 },
    { expect = [[_G.exists(_G.unused)]] },

    -- :Image! orphans
    {
      lua = [[
        _G.shown_at, _G.slow = nil, true
        _G.editor()
        vim.cmd("edit " .. vim.fn.fnameescape(_G.site .. "/docs/guide.md"))
      ]],
      note = "a document of the project",
    },
    { input = ":Image! orphans<CR>", note = "the command" },
    { wait = [[_G.typing()]], timeout = 5000, note = "the editor searches" },
    { input = "<CR>l<CR>", note = "typed meanwhile: the image and Yes, if list and question took it" },
    { wait = [[_G.asks("unused.png")]], timeout = 10000, note = "the list is there, nothing was picked" },
    { lua = [[_G.settled = vim.uv.now() + 300]] },
    { wait = [[vim.uv.now() > _G.settled]], timeout = 5000 },
    { expect = [[not _G.asks("for good?")]], note = "and nothing is asked" },
    { lua = [[_G.shown_at = nil]] },
    { input = "<CR>l<CR>y", note = "pick the image, and all of a Yes at once" },
    { wait = [[_G.asks("for good?")]], timeout = 10000, note = "the question is there" },
    { lua = [[_G.settled = vim.uv.now() + 300]] },
    { wait = [[vim.uv.now() > _G.settled]], timeout = 5000 },
    { expect = [[_G.asks("for good?")]], note = "still open" },
    { expect = [[_G.exists(_G.unused)]] },
    { wait = [[vim.uv.now() > _G.shown_at + _G.GRACE + 100]], timeout = 10000 },
    { keys = "y", note = "a key typed after that is an answer" },
    { wait = [[not _G.exists(_G.unused)]], timeout = 10000, note = "Yes deletes for good" },
    { expect = [[not _G.exists(_G.bin .. "/unused.png")]], note = "past the trash" },
  },
}
