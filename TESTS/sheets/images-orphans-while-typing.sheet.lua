-- Feature images.orphans-command (TESTS/sheets/features.lua): `:Image orphans` searches while the editor goes on. All
-- keys are real ones from outside; what the search found is held back until the sheet lets it go, so that every key
-- before that is typed during the search.
return {
  id = "images.orphans-while-typing",
  feature = "images.orphans-command",
  title = "images.nvim: :Image orphans searches in the background, can be stopped and does not take keys meant for a text",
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
        _G.unused = _G.site .. "/docs/assets/unused.png"
        _G.editor()
        vim.cmd("edit " .. vim.fn.fnameescape(_G.site .. "/docs/guide.md"))
        _G.hold()
      ]],
      note = "a document of the project",
    },

    -- somebody who writes on
    { input = ":Image orphans<CR>", note = "the command" },
    { wait = [[_G.noted("looking for orphaned images")]], timeout = 5000, note = "it says that it searches" },
    { input = ":Image orphans<CR>", note = "once more" },
    { wait = [[_G.noted("still looking for orphaned images")]], timeout = 5000, note = "no second search" },
    { input = ":new<CR>ione", note = "another window, and a text" },
    { wait = [[vim.fn.mode() == "i" and _G.held() == 1]], timeout = 10000 },
    { lua = [[_G.let_go()]], note = "the search ends in the middle of a word" },
    { input = "l<CR>y<Esc>", note = "typing goes on" },
    { wait = [[vim.fn.mode() == "n"]], timeout = 5000 },
    {
      expect = [[_G.eq(vim.api.nvim_buf_get_lines(0, 0, -1, false), { "onel", "y" })]],
      note = "every key went into the text",
    },
    { expect = [[_G.exists(_G.unused)]] },
    { expect = [[_G.noted("1 orphaned image(s) found for guide.md")]], note = "a message says what was found" },
    { input = ":close!<CR>:Image orphans<CR>", note = "back in the document, the command again" },
    { wait = [[_G.float_text():find("unused.png", 1, true) ~= nil]], timeout = 5000, note = "shows the list" },
    { input = "<Esc>" },
    { wait = [[not _G.float_text():find("unused.png", 1, true)]], timeout = 5000 },

    -- stopped
    { lua = [[_G.hold()]] },
    { input = ":Image orphans<CR>" },
    { wait = [[_G.held() == 1]], timeout = 10000 },
    { input = ":Image orphans cancel<CR>" },
    { wait = [[_G.noted("search stopped")]], timeout = 5000 },
    { lua = [[_G.let_go(); _G.settled = vim.uv.now() + 300]] },
    { wait = [[vim.uv.now() > _G.settled]], timeout = 5000 },
    { expect = [[not _G.float_text():find("unused.png", 1, true)]], note = "a search that was stopped offers nothing" },

    -- to the end; the last look does not keep the user either
    { input = ":Image orphans<CR>" },
    { wait = [[_G.float_text():find("unused.png", 1, true) ~= nil]], timeout = 10000, note = "the list" },
    { lua = [[_G.hold()]] },
    { input = "<CR>", note = "pick the image" },
    { wait = [[_G.takes_answer("Move 'unused.png' to the trash?")]], timeout = 10000, note = "the question" },
    { input = "l<CR>", note = "Yes" },
    { wait = [[_G.held() == 1]], timeout = 10000, note = "the documents are read once more" },
    { input = "Goa line<Esc>", note = "the user writes on" },
    { wait = [[vim.fn.getline("$") == "a line" and vim.fn.mode() == "n"]], timeout = 5000 },
    { expect = [[_G.exists(_G.unused)]], note = "nothing goes before the look is through" },
    { lua = [[_G.let_go()]] },
    { wait = [[not _G.exists(_G.unused)]], timeout = 10000, note = "the image is gone" },
    { expect = [[_G.exists(_G.bin .. "/unused.png")]], note = "to the trash" },
  },
}
