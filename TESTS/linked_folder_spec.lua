-- TESTS/linked_folder_spec.lua — a folder that is reached by a link (`~/notes`, `/tmp` on macOS). Neovim gives a buffer
-- and the working directory the place where the folder really is, everybody else has the path as it was written.
-- The link is made here, so every system checks this. Nothing is drawn: the terminal is a stand-in.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local index, orphans = require("images.orphan_index"), require("images.orphans")
  local terminal, zen, view = require("images.terminal"), require("images.zen"), require("images.buffer_view")
  local config = require("images.config")
  local real = { draw = terminal.draw, available = terminal.available, capability = terminal.capability }
  local cwd = vim.fn.getcwd()
  local drawn = {}
  terminal.draw = function(path)
    drawn[#drawn + 1] = vim.fs.basename(path)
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

    -- ── the pictures of a document ─────────────────────────────────────────
    H.write(there .. "/doc.md", "![a](a.png)\n![b](b.png)\n![c](c.png)\n")
    vim.cmd.edit(vim.fn.fnameescape(there .. "/doc.md"))
    H.ok(zen.open(link .. "/b.png"), "opened by the link")
    vim.wait(30)
    drawn = {}
    H.ok(zen.page(1), "the next picture")
    vim.wait(30)
    H.eq(drawn[1], "c.png", "the one behind it in the document, not the first one")
    zen.close()
    H.write(there .. "/twice.md", ("![b](b.png)\n![b](%s/b.png)\n![c](c.png)\n"):format(link))
    vim.cmd.edit(vim.fn.fnameescape(there .. "/twice.md"))
    H.eq(#require("images.scan").pictures(0), 2, "one picture under two names is one")
    vim.cmd("enew!")

    -- ── the search for unused images ───────────────────────────────────────
    config.setup(nil) -- paste.dir = "assets"
    H.git_ignores()
    H.write(there .. "/assets/new.png", "x")
    H.write(there .. "/assets/unused.png", "x")
    H.write(there .. "/page.md", "nothing yet\n")
    vim.cmd.edit(vim.fn.fnameescape(link .. "/page.md"))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "![](assets/new.png)" })
    for _, root in ipairs({ there, link }) do
      local result = index.scan_sync(root, { steady = true })
      H.eq(result.reason, nil)
      H.falsy(result.orphans[root .. "/assets/new.png"], "linked in a document that is not written yet: " .. root)
      H.ok(result.orphans[root .. "/assets/unused.png"], "linked nowhere: " .. root)
      H.ok(result.still(), "nothing was edited since")
      vim.api.nvim_buf_set_lines(0, 1, 1, false, { "more" })
      H.falsy(result.still(), "edited since: " .. root)
    end
    vim.cmd("enew!")

    vim.fn.mkdir(there .. "/docs/deep", "p")
    vim.cmd.cd(vim.fn.fnameescape(there))
    H.eq(orphans.project_root(link .. "/docs/deep"), link, "the working directory holds the document, by a link too")
    H.eq(orphans.project_root(there .. "/docs/deep"), there)
    vim.cmd.cd(vim.fn.fnameescape(there .. "/docs"))
    H.eq(orphans.project_root(link .. "/assets"), link .. "/assets", "one beside it does not")
    vim.cmd.cd(vim.fn.fnameescape(cwd))

    local os_homedir = vim.uv.os_homedir
    vim.uv.os_homedir = function()
      return link
    end
    local too_wide = require("images.integrations.tree").too_wide
    local by_link, by_real, below = too_wide(link), too_wide(there), too_wide(there .. "/docs")
    vim.uv.os_homedir = os_homedir
    H.ok(by_link and by_real, "a home folder that is a link is too wide by both names")
    H.falsy(below, "a folder in it is not")

    -- ── a link relative to $REPOS_DIR ──────────────────────────────────────
    local repos = vim.env.REPOS_DIR
    vim.env.REPOS_DIR = link
    local link_path = require("images.paste").resolve_link_path
    local by_name, by_place = link_path(link .. "/p/a.png", "a.png", "repos"), link_path(there .. "/p/a.png", "a.png", "repos")
    local outside = link_path(base .. "/p/a.png", "a.png", "repos")
    vim.env.REPOS_DIR = repos
    H.eq(by_name, "p/a.png")
    H.eq(by_place, "p/a.png", "a document has the real folder")
    H.eq(outside, "a.png", "beside it: relative to the document")
  end)
  pcall(zen.close)
  vim.cmd("silent! only!")
  vim.cmd("enew!")
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  terminal.draw, terminal.available, terminal.capability = real.draw, real.available, real.capability
  config.setup(nil)
  view.register(config.get())
  if not passed then error(failure, 0) end
end
