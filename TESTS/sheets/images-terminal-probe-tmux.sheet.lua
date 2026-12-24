-- The terminal probe in a real tmux: a server of the sheet's own, with one client, the terminal of the pty engine. tmux
-- asked that terminal for its name when it attached (XTVERSION) and keeps the answer in `#{client_termtype}`;
-- images.nvim must read it there, and `:Image check` must name that terminal and not tmux. The terminal is the
-- libvterm inside Neovim, which answers with its own name; what follows from a name on the list (WezTerm) is
-- images.terminal-probe, with a stand-in for tmux. No `feature`: a sheet that can skip (Windows, no tmux, tmux before
-- 3.3) must not count against the catalog.
return {
  id = "images.terminal-probe-tmux",
  title = "images.nvim: in a real tmux :Image check names the terminal outside",
  engine = "pty",
  requires = {
    { lua = [[vim.fn.has("win32") == 0]], reason = "there is no tmux on Windows" },
    { lua = [[vim.api.nvim_ui_send ~= nil]], reason = "Neovim 0.11 asks no terminal its name (nvim_ui_send came with 0.12)" },
  },
  tmux = { allow_passthrough = true },
  sizes = { { rows = 30, cols = 100 } },
  steps = {
    {
      lua = [[dofile(vim.fn.getcwd() .. "/TESTS/sheets/_helpers.lua")
        function _G.outside()
          local out = vim.fn.system({ "tmux", "display-message", "-p", "-t", vim.env.TMUX_PANE, "#{client_termtype}" })
          return vim.v.shell_error == 0 and vim.trim(out) or ""
        end]],
      note = "in a tmux of the sheet's own",
    },
    { wait = [[_G.outside() ~= ""]], timeout = 10000, note = "tmux knows the terminal outside" },
    {
      lua = [[_G.name = _G.outside()
        require("images").setup({ deps_popup = false, tree = false, display = { terminal_probe = true } })]],
      note = "images.nvim set up with its terminal probe",
    },
    {
      wait = [[require("images.xtversion").status().state ~= "pending"]],
      timeout = 10000,
      note = "the probe has its answer",
    },
    { keys = ":Image check<CR>", note = ":Image check" },
    {
      wait = [[_G.noted("(`#{client_termtype}`) as `" .. _G.name .. "`")]],
      timeout = 5000,
      note = "it names the terminal outside, as tmux reports it",
    },
    { expect = [[not _G.name:find("tmux", 1, true) and not _G.noted("answered `tmux")]], note = "which is not tmux" },
  },
  manual = {
    "In WezTerm inside tmux 3.3+: :Image check names WezTerm, and :Image shows the picture",
  },
}
