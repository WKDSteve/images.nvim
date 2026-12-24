-- TESTS/orphans_async_spec.lua — `:Image orphans` searches while the editor goes on: one search at a time, it can be
-- stopped, it shows nothing to somebody who went on elsewhere, and its last look before the file goes holds only when
-- nothing changed while it looked. The same for the delete in the tree.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  local job = require("images.orphan_job")
  local images = require("images")
  local dialog = require("lib.nvim.ui.dialog")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local root = index.norm(vim.uv.fs_realpath(base) or base)
  local function write(rel, text)
    H.write(root .. "/" .. rel, text or "x")
    return root .. "/" .. rel
  end
  write(".git/config", "[core]\n")
  write("docs/doc.md", "nothing\n")
  write("docs/one.md", "nothing\n")
  write("docs/two.md", "nothing\n")
  local pic = write("docs/assets/pic.png")
  local other = write("docs/assets/other.png")
  local buf_before = vim.api.nvim_get_current_buf()
  local buf = vim.fn.bufadd(root .. "/docs/doc.md")
  vim.fn.bufload(buf)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two" })
  vim.bo[buf].modified = false

  local before = {
    trash = package.loaded["lib.nvim.fs.trash"],
    kit = package.loaded["ui.kit"],
    notify = vim.notify,
    yesno = dialog.yesno,
    scan = index.scan,
    slice = index.SLICE_MS,
    note = job.NOTE_MS,
    stat = vim.uv.fs_stat,
    open = vim.uv.fs_open,
  }
  local said, lists, asked, sent, scans, answer = {}, {}, {}, {}, 0, nil
  local walks = 0 -- searches that were held and did their work after all
  local held ---@type (fun())[]|nil  searches wait here until they are let go
  ---@diagnostic disable: duplicate-set-field
  vim.notify = function(message)
    said[#said + 1] = message
  end
  package.loaded["ui.kit"] = {
    select = function(o)
      lists[#lists + 1] = o
    end,
  }
  local bin_before = package.loaded["lib.nvim.fs.trash.recycle_bin"]
  package.loaded["lib.nvim.fs.trash.recycle_bin"] = {} -- the double loses nothing, on Windows neither
  package.loaded["lib.nvim.fs.trash"] = {
    trash = function(path, cb)
      sent[#sent + 1] = path
      cb(os.remove(path) == true)
    end,
  }
  dialog.yesno = function(question, _, cb)
    asked[#asked + 1] = question
    answer = cb
  end
  index.scan = function(at, on_done, opts)
    scans = scans + 1
    if not held then return before.scan(at, on_done, opts) end
    local cancelled, cancel = false, nil
    held[#held + 1] = function()
      if cancelled then return end
      walks = walks + 1
      cancel = before.scan(at, on_done, opts)
    end
    return function()
      cancelled = true
      if cancel then cancel() end
    end
  end

  local function fresh()
    said, lists, asked, sent, scans, answer = {}, {}, {}, {}, 0, nil
  end
  ---Let the held searches go and wait for the end.
  local function let_go()
    local waiting = held or {}
    held = nil
    for _, go in ipairs(waiting) do
      go()
    end
    H.searched()
  end
  local function turn()
    vim.wait(30)
  end

  local ran, failure = pcall(function()
    -- ── one search, which says that it runs and can be stopped ──────────────
    job.NOTE_MS = 1
    held = {}
    images.orphans()
    H.eq(#lists, 0, "the command does not wait for the search")
    vim.wait(5000, function()
      return #said > 0
    end, 5)
    H.eq(#said, 1, "a search that takes a while says so")
    H.contains(said[1], "looking for orphaned images")
    H.contains(said[1], "`:Image orphans cancel` stops it")
    images.orphans()
    images.orphans({ permanent = false })
    turn()
    H.eq(scans, 1, "calling again starts no second search")
    H.contains(said[2], "still looking for orphaned images")
    let_go()
    H.eq(#lists, 1, "one list")
    H.eq(#lists[1].items, 2)
    H.eq(#asked, 0)

    fresh()
    held = {}
    images.orphans()
    turn()
    job.cancel()
    H.contains(said[#said], "stopped")
    walks = 0
    let_go()
    H.eq(walks, 0, "the search itself ends")
    turn()
    H.eq(#lists, 0, "a search that was stopped offers nothing")
    H.eq(job.running(), nil)
    fresh()
    job.cancel()
    H.contains(said[1], "no search", "nothing to stop")
    fresh()
    index.SLICE_MS = 0
    images.orphans()
    vim.wait(2000, function()
      return scans == 1
    end, 1)
    vim.schedule(job.cancel)
    turn()
    index.SLICE_MS = before.slice
    vim.wait(100)
    H.eq(#lists, 0, "nor one stopped in the middle")

    -- a quick one needs no message
    fresh()
    job.NOTE_MS = 1000
    images.orphans()
    H.searched()
    H.eq(#said, 0, "nothing is said about a quick search")
    H.eq(#lists, 1)

    -- ── a search that fails ends, and offers nothing ────────────────────────
    fresh()
    vim.uv.fs_open = function()
      error("broken")
    end
    images.orphans()
    H.searched()
    vim.uv.fs_open = before.open
    H.eq(#lists, 0)
    H.contains(said[1], "the search failed")

    -- ── the user went on elsewhere: a message, and the list on demand ───────
    local win = vim.api.nvim_get_current_win()
    for what, go in pairs({
      window = function()
        vim.cmd("new")
        return function()
          vim.cmd("close")
        end
      end,
      buffer = function()
        vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(true, false))
        return function()
          vim.api.nvim_set_current_buf(buf)
        end
      end,
      cursor = function()
        vim.api.nvim_win_set_cursor(0, { 2, 1 })
        return function()
          vim.api.nvim_win_set_cursor(0, { 1, 0 })
        end
      end,
      text = function()
        vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "more" })
        return function()
          vim.bo[buf].modified = false
        end
      end,
    }) do
      fresh()
      held = {}
      images.orphans()
      turn()
      local back = go()
      let_go()
      H.eq(#lists, 0, what .. ": no list for somebody who went on")
      H.contains(said[1], "2 orphaned image(s) found for doc.md, `:Image orphans` there shows them", what)
      back()
      H.eq(vim.api.nvim_get_current_win(), win, "fixture")
      images.orphans()
      H.eq(scans, 1, what .. ": no new search for it")
      H.eq(#lists, 1, "the list that was found")
      images.orphans()
      H.searched()
      H.eq(scans, 2, "the next call searches again")
    end
    -- what was found is not shown when it is gone by then
    fresh()
    held = {}
    images.orphans()
    turn()
    vim.cmd("new")
    let_go()
    vim.cmd("close")
    os.remove(other)
    images.orphans()
    H.eq(#lists[1].items, 1, "an image that is gone is not in the list")
    write("docs/assets/other.png")

    -- the document is closed meanwhile
    fresh()
    local closing = vim.fn.bufadd(root .. "/docs/one.md")
    vim.fn.bufload(closing)
    vim.api.nvim_set_current_buf(closing)
    held = {}
    images.orphans()
    turn()
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_delete(closing, { force = true })
    let_go()
    H.eq(#lists, 0)
    H.contains(said[1], "closed or renamed")

    -- a document or a folder that gets another name while the project is read: read again from the start
    index.SLICE_MS = 0
    job.NOTE_MS = 60000 -- a slice each millisecond takes a while on Windows, and only a reason to give up may be said
    for what, hook in pairs({
      document = function(rename)
        vim.uv.fs_stat = function(path, ...)
          if vim.endswith(path, "/notes/link.md") then rename() end
          return before.stat(path, ...)
        end
      end,
      folder = function(rename)
        local scandir = vim.uv.fs_scandir
        vim.uv.fs_scandir = function(path, ...)
          if vim.endswith(path, "/notes") then
            vim.uv.fs_scandir = scandir
            rename()
          end
          return scandir(path, ...)
        end
      end,
    }) do
      fresh()
      write("notes/link.md", "../docs/assets/pic.png")
      hook(function()
        vim.uv.fs_rename(root .. "/notes", root .. "/docs/aaa")
      end)
      images.orphans()
      H.searched()
      vim.uv.fs_stat = before.stat
      H.eq(vim.uv.fs_stat(root .. "/notes"), nil, "fixture: " .. what)
      H.eq(#said, 0, what .. ": no reason to give up")
      H.eq(#lists[1].items, 1, what .. ": the link is found where it is now")
      H.eq(lists[1].items[1].path, other)
      vim.fn.delete(root .. "/docs/aaa", "rf")
    end
    index.SLICE_MS = before.slice
    job.NOTE_MS = 1000

    -- ── the last look before the file goes ──────────────────────────────────
    ---Pick pic.png, say yes, and wait for the end.
    local function delete_pic(during)
      fresh()
      images.orphans()
      H.searched()
      for _, item in ipairs(lists[1].items) do
        if item.path == pic then lists[1].on_select(item) end
      end
      if during then during() end
      answer(true)
    end
    -- stopped
    delete_pic(function()
      held = {}
    end)
    turn()
    H.eq(#sent, 0, "nothing goes before the look is through")
    job.cancel()
    let_go()
    H.eq(#sent, 0, "stopped: the file stays")
    -- another search is on its way: no second one, and no delete without a look
    delete_pic(function()
      held = {}
      images.orphans()
    end)
    H.contains(said[#said], "not deleted: pic.png")
    let_go()
    H.eq(#sent, 0)

    -- In which order the documents are read. A link that moves from one that was not read yet to one that was is
    -- in neither text.
    local order = {}
    vim.uv.fs_open = function(path, ...)
      local name = path:match("(%w+)%.md$")
      if name == "one" or name == "two" then
        if not vim.list_contains(order, name) then order[#order + 1] = name end
      end
      return before.open(path, ...)
    end
    index.scan_sync(root, { fresh = true })
    vim.uv.fs_open = before.open
    H.eq(#order, 2, "fixture: both are read")
    local first, second = "docs/" .. order[1] .. ".md", "docs/" .. order[2] .. ".md"
    index.SLICE_MS = 0
    delete_pic(function()
      write(second, "![](assets/pic.png)\n")
      local moved = false
      vim.uv.fs_open = function(path, ...)
        if not moved and vim.endswith(path, first) then
          moved = true
          vim.schedule(function()
            write(first, "![](assets/pic.png)\n")
            write(second, "nothing\n")
          end)
        end
        return before.open(path, ...)
      end
    end)
    H.searched()
    vim.uv.fs_open = before.open
    H.eq(#sent, 0, "a link that moved while the project was read keeps its image")
    H.contains(said[#said], "not deleted: pic.png")
    write(first, "nothing\n")

    -- the same in a buffer that is not written, at the very end of the search
    local open = vim.fn.bufadd(root .. "/" .. first)
    vim.fn.bufload(open)
    delete_pic(function()
      local looks = 0
      vim.uv.fs_stat = function(path, ...)
        if vim.endswith(path, second) then
          looks = looks + 1
          if looks == 3 then -- before it is read, when it is read, after everything was read
            vim.schedule(function()
              vim.api.nvim_buf_set_lines(open, 0, -1, false, { "![](assets/pic.png)" })
            end)
          end
        end
        return before.stat(path, ...)
      end
    end)
    H.searched()
    vim.uv.fs_stat = before.stat
    H.ok(vim.bo[open].modified, "fixture: the link was typed during the look")
    H.eq(#sent, 0, "a link typed while the project was read keeps its image")
    vim.api.nvim_buf_delete(open, { force = true })

    -- a project that never comes to rest
    delete_pic(function()
      local n = 0
      vim.uv.fs_open = function(path, ...)
        if vim.endswith(path, second) then
          n = n + 1
          vim.schedule(function()
            write(second, ("nothing %d\n"):format(n))
          end)
        end
        return before.open(path, ...)
      end
    end)
    H.searched()
    vim.uv.fs_open = before.open
    H.eq(#sent, 0, "it keeps its images")
    H.contains(said[#said], "changed while the project was searched")
    H.contains(said[#said], ".md", "and says why")

    index.SLICE_MS = before.slice
    delete_pic()
    H.searched()
    turn()
    H.eq(table.concat(sent, "|"), pic, "nothing changed: it goes")
    write("docs/assets/pic.png")

    -- ── the tree ────────────────────────────────────────────────────────────
    local tree = require("images.integrations.tree")
    local cwd = vim.fn.getcwd()
    vim.uv.chdir(root)
    tree.rescan(true)
    H.ok(vim.wait(5000, function()
      return tree.is_orphan(pic) and tree.is_orphan(other)
    end, 1))
    vim.uv.chdir(cwd)
    fresh()
    held = {}
    tree.delete({ pic })
    turn()
    H.eq(scans, 1)
    tree.delete({ pic })
    images.orphans()
    turn()
    H.eq(scans, 1, "one search at a time, whoever asks")
    vim.cmd("new")
    let_go()
    vim.cmd("close")
    H.eq(#asked, 0, "no question for somebody who went on elsewhere")
    H.contains(said[#said], "nothing was deleted")
    fresh()
    held = {}
    tree.delete({ pic })
    turn()
    job.cancel()
    let_go()
    H.eq(#asked, 0, "stopped: nothing is asked")

    -- of several, the second is linked in a buffer while the first goes
    fresh()
    local judged_ms = tree.JUDGED_MS
    tree.JUDGED_MS = 60000
    local works = package.loaded["lib.nvim.fs.trash"].trash
    package.loaded["lib.nvim.fs.trash"].trash = function(path, cb)
      if #sent == 0 then
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![](assets/" .. (path == pic and "other" or "pic") .. ".png)" })
      end
      works(path, cb)
    end
    tree.delete({ pic, other })
    H.searched()
    answer(true)
    H.ok(
      vim.wait(5000, function()
        return #said > 0 and job.running() == nil
      end, 1),
      "it ends"
    )
    tree.JUDGED_MS = judged_ms
    H.eq(#sent, 1, "the verdict does not outlive an edit")
    H.contains(said[1], "1 image is linked by now")
  end)

  held = nil
  if job.running() then job.cancel() end
  index.scan, index.SLICE_MS, job.NOTE_MS = before.scan, before.slice, before.note
  vim.uv.fs_stat, vim.uv.fs_open = before.stat, before.open
  vim.notify, dialog.yesno = before.notify, before.yesno
  package.loaded["ui.kit"], package.loaded["lib.nvim.fs.trash"] = before.kit, before.trash
  package.loaded["lib.nvim.fs.trash.recycle_bin"] = bin_before
  ---@diagnostic enable: duplicate-set-field
  require("images.integrations.tree").unregister()
  vim.api.nvim_set_current_buf(buf_before)
  vim.api.nvim_buf_delete(buf, { force = true })
  vim.fn.delete(root, "rf")
  H.ok(ran, tostring(failure))
end
