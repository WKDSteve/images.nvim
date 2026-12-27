-- The real trash behind the delete of an unreferenced image: no stand-in program, the backend of filetree.nvim
-- starts what the platform has (Windows PowerShell, macOS `trash`; Linux is left out, `gio trash` refuses a temp folder on another filesystem). The file is a throw-away
-- 1x1 PNG the sheet wrote into its own temp folder, never a real image. It moves a file into the real trash of the
-- machine and leaves it there, so it runs only when asked for (`IMAGES_REAL_TRASH=1`) and never on CI; a skip is
-- reported, not green.
-- Not a feature sheet (no `feature`): a skip under CI would otherwise be red.
return {
  id = "images.tree-orphan-delete-real-trash",
  title = "images.nvim: deleting an unreferenced throw-away image really leaves its folder through the real trash",
  task = "images.nvim/abnahme-orphan-images-in-the-own-tree",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  requires = {
    {
      lua = [[vim.env.IMAGES_REAL_TRASH == "1"]],
      reason = "moves a file into the real trash: set IMAGES_REAL_TRASH=1 to run it",
    },
    {
      lua = [[(vim.env.CI == nil or vim.env.CI == "" or vim.env.CI == "0" or vim.env.CI == "false")]],
      reason = "moves a file into the real trash of the machine: local runs only, not on CI",
    },
    {
      lua = [[vim.fn.has("win32") == 1 or (vim.fn.has("mac") == 1 and vim.fn.executable("trash") == 1)]],
      reason = "the real trash is tried on Windows and macOS only (gio trash fails for a file in a temp folder on another filesystem, and in WSL2)",
    },
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua").add_deps()]],
      reason = "filetree.nvim or ui.nvim is not beside this repository",
    },
  },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua"); _G.boot({ trash = "program" })]],
      note = "the project site in the temp folder, the own tree with its real trash backend",
    },
    {
      expect = [[vim.startswith(vim.fs.normalize(_G.site), vim.fs.normalize(vim.uv.fs_realpath(vim.fn.tempname():match("^(.*)[/\\][^/\\]*$"))))]],
      note = "the throw-away files live below the temp folder",
    },
    { lua = [[_G.on(_G.site, "docs/assets/unused.png")]] },
    {
      wait = [[_G.row_has(_G.site .. "/docs/assets/unused.png", "orphan")]],
      timeout = 10000,
      note = "the image nobody links has its badge",
    },
    { lua = [[_G.right_click(_G.site .. "/docs/assets/unused.png")]], note = "a right click on the image" },
    { wait = [[#_G.floats() > 0]], timeout = 5000, note = "the context menu is open" },
    { expect = [[_G.menu_on("Delete this unreferenced image")]], note = "it offers to delete it" },
    { keys = "<CR>", note = "pick the entry" },
    { wait = [[_G.float_text():find("Send to trash?", 1, true) ~= nil]], timeout = 5000, note = "the tree asks" },
    { expect = [[_G.exists(_G.site .. "/docs/assets/unused.png")]], note = "nothing happened before the answer" },
    { lua = [[vim.wait(700)]], note = "a question that came after a slow search takes no key for half a second" },
    { keys = "h", note = "move to Yes" },
    { keys = "<CR>", note = "and confirm" },
    {
      wait = [[not _G.exists(_G.site .. "/docs/assets/unused.png")]],
      timeout = 30000,
      note = "the real trash took the image: it is gone from its folder",
    },
    {
      expect = [[_G.exists(_G.site .. "/docs/assets/linked.png")]],
      note = "the linked image beside it is still there",
    },
    {
      wait = [[_G.line_of(_G.site .. "/docs/assets/unused.png") == nil]],
      timeout = 10000,
      note = "the tree drops its line",
    },
    { expect = [[_G.eq(_G.loud(), "")]], note = "nothing was said at warning level" },
  },
  manual = {
    "The throw-away image can be restored from the real trash (Recycle Bin, Finder trash, gio) and the undo of the tree brings it back",
  },
}
