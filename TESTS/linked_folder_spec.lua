-- TESTS/linked_folder_spec.lua — a folder that is reached by a link (`~/notes`, `/tmp` on macOS). Neovim gives a buffer
-- and the working directory the place where the folder really is, everybody else has the path as it was written.
-- The link is made here, so every system checks this. Nothing is drawn: the terminal is a stand-in.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  local terminal, view = require("images.terminal"), require("images.buffer_view")
  local config = require("images.config")
  local real = { draw = terminal.draw, available = terminal.available, capability = terminal.capability }
  local cwd = vim.fn.getcwd()
  terminal.draw = function()
    return true
  end
  terminal.available = function()
    return true
  end
  terminal.capability = function()
    return { ok = true }
  end

  local passed, failure = pcall(H.tmpdir, function(base)
    base = index.norm(assert(vim.uv.fs_realpath(base)))
    local there, link = base .. "/there", base .. "/link"
    vim.fn.mkdir(there, "p")
    -- on Windows a junction, which needs no privilege
    local made, why = vim.uv.fs_symlink(there, link, { dir = true, junction = true })
    if not made then
      print("n/a  no link to a folder can be made here: " .. tostring(why))
      return
    end
    local testcard = require("images.testcard")
    for i, name in ipairs({ "a", "b", "c" }) do
      H.write(there .. "/" .. name .. ".png", testcard.build(100 * i, 100))
    end

    -- ── :saveas from a picture buffer: refused, and the buffer keeps its name ──
    config.setup({ display = { show_on_open = true, terminal_probe = false }, tree = false })
    view.register(config.get())
    vim.cmd.edit(vim.fn.fnameescape(link .. "/a.png"))
    local picture, before = vim.api.nvim_get_current_buf(), vim.api.nvim_buf_get_name(0)
    H.ok(view.file_of(picture), "a picture buffer")
    for _, target in ipairs({ link .. "/new.png", there .. "/new.png" }) do
      H.falsy(pcall(vim.cmd, "saveas " .. vim.fn.fnameescape(target)), "saveas is refused")
      H.eq(vim.api.nvim_buf_get_name(picture), before, "the old name: " .. vim.fs.basename(vim.fs.dirname(target)))
      H.eq(vim.uv.fs_stat(target), nil, "nothing is written")
    end
    H.falsy(pcall(vim.cmd, "write! " .. vim.fn.fnameescape(link .. "/b.png")), "so is :w to another picture")
    H.eq(vim.api.nvim_buf_get_name(picture), before)
    vim.cmd("enew!")
  end)
  vim.cmd("silent! only!")
  vim.cmd("enew!")
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  terminal.draw, terminal.available, terminal.capability = real.draw, real.available, real.capability
  config.setup(nil)
  view.register(config.get())
  if not passed then error(failure, 0) end
end
