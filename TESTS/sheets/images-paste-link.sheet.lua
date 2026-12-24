-- Feature images.paste (TESTS/sheets/features.lua): an image is in the clipboard. With a word marked, the paste key and
-- `:'<,'>Image paste` put the link in place of the word, which becomes its alt text; without a selection the alt text is
-- empty. Each time the PNG lies beside the note, byte for byte. images.paste.sheet.lua is the clipboard without an image.
-- The clipboard of the machine is neither read nor filled: the programs are stand-ins (`fakes`), and because a
-- stand-in cannot print a PNG, their start is answered here with the fixture hello.png. On Linux by a real process
-- that writes it to stdout, as wl-paste does; macOS (`pngpaste <file>`) and the PowerShell worker of Windows get
-- the file written.
return {
  id = "images.paste-link",
  feature = "images.paste",
  task = "images.nvim/abnahme-runde-images-nvim-im-echten-editor",
  title = "images.nvim: a pasted image takes the place of the marked word, which becomes the alt text of the link",
  engine = "rpc",
  sizes = { { rows = 24, cols = 100 } },
  fakes = { "powershell", "pngpaste", "wl-paste", "xclip" },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        _G.desk()
        _G.png = _G.desk_root .. "/clipboard.png"
        assert(vim.uv.fs_copyfile(_G.desk_root .. "/assets/hello.png", _G.png))
        _G.asked = {}
        local system = vim.system
        vim.system = function(argv, opts, on_exit)
          if argv[1] == "wl-paste" then
            _G.asked[#_G.asked + 1] = table.concat(argv, " ")
            return system({ "cat", _G.png }, opts, on_exit)
          elseif argv[1] == "pngpaste" then
            _G.asked[#_G.asked + 1] = argv[1]
            vim.uv.fs_copyfile(_G.png, argv[2])
            return vim.schedule(function() on_exit({ code = 0, signal = 0, stdout = "", stderr = "" }) end)
          end
          return system(argv, opts, on_exit)
        end
        require("images.win_clipboard_worker").save_to_file = function(out, done)
          _G.asked[#_G.asked + 1] = "worker"
          vim.uv.fs_copyfile(_G.png, out)
          vim.schedule(function() done(true) end)
        end
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "The harbour at night", "Some boats there", "", "" })
        vim.bo.filetype = "markdown" -- the child detects no file types; the keys come with this one
        -- line `n` with the file name of the link as NAME; the file behind it has the bytes of the clipboard
        function _G.pasted(n)
          local line = _G.lines()[n]
          local target = line:match("%]%((assets/notes%-[%d-]+%.png)%)")
          if not target then return line end
          local file = _G.desk_root .. "/" .. target
          _G.eq(vim.fn.readblob(file) == vim.fn.readblob(_G.png), true)
          return (line:gsub(vim.pesc(target), "NAME"))
        end]],
      note = "a note, images.nvim set up; the clipboard holds a PNG (a stand-in, not the one of this machine)",
    },
    { lua = [[_G.cursor_on("harbour")]], note = "the cursor on a word" },
    { keys = "viw<Bslash>iv", note = "the word marked, then the paste key (<leader>iv)" },
    { wait = [[_G.lines()[1]:find("![", 1, true) or _G.loud() ~= ""]], timeout = 15000, note = "the paste has answered" },
    {
      expect = [[_G.eq(_G.loud(), "") and _G.eq(_G.pasted(1), "The ![harbour](NAME) at night")]],
      note = "the word is the alt text of the link, and the PNG lies beside the note",
    },
    { lua = [[_G.cursor_on("boats")]], note = "the cursor on another word" },
    { keys = "viw:Image paste<CR>", note = "marked, then :'<,'>Image paste" },
    { wait = [[_G.lines()[2]:find("![", 1, true) or _G.loud() ~= ""]], timeout = 15000, note = "the paste has answered" },
    {
      expect = [[_G.eq(_G.loud(), "") and _G.eq(_G.pasted(2), "Some ![boats](NAME) there")]],
      note = "the same through the command",
    },
    { lua = [[vim.api.nvim_win_set_cursor(0, { 3, 0 })]], note = "an empty line, nothing marked" },
    { keys = "<Bslash>iv", note = "the paste key" },
    { wait = [[_G.lines()[3] ~= "" or _G.loud() ~= ""]], timeout = 15000, note = "the paste has answered" },
    {
      expect = [[_G.eq(_G.loud(), "") and _G.eq(_G.pasted(3), "![](NAME)")]],
      note = "a link with an empty alt text: the words marked before do not count",
    },
    { lua = [[vim.api.nvim_win_set_cursor(0, { 4, 0 })]], note = "the next empty line" },
    { keys = ":Image paste<CR>", note = ":Image paste" },
    { wait = [[_G.lines()[4] ~= "" or _G.loud() ~= ""]], timeout = 15000, note = "the paste has answered" },
    { expect = [[_G.eq(_G.loud(), "") and _G.eq(_G.pasted(4), "![](NAME)")]], note = "the same through the command" },
    {
      expect = [[_G.eq(#vim.fn.globpath(_G.desk_root, "assets/notes-*.png", false, true), 4)]],
      note = "four pastes, four files: none took the place of another",
    },
    {
      expect = [[(function()
        local program = vim.fn.has("win32") == 1 and "worker" or vim.fn.has("mac") == 1 and "pngpaste"
          or "wl-paste --type image/png"
        return _G.eq(_G.asked, { program, program, program, program })
      end)()]],
      note = "the clipboard program of this platform was asked for an image each time",
    },
  },
  manual = {
    "With a real screenshot in the clipboard, once per system (Windows, macOS, Wayland, X11): :Image paste writes it "
      .. "beside the note",
  },
}
