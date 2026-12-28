-- TESTS/browse_async_spec.lua — `:Image pickers` does not hold the editor while the file helper lists.
--
-- The file helper and its listing are stand-ins: the spec answers the listing by hand, so it says what the user does
-- in between.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local browse, config = require("images.browse"), require("images.config")
  local real = {
    helper = package.loaded["lib.nvim.fs.helper"],
    fast = package.loaded["lib.nvim.fs.fast"],
    pick = package.loaded["lib.nvim.pick"],
    notify = vim.notify,
  }
  local listings, offered, said = {}, {}, {}
  package.loaded["lib.nvim.fs.helper"] = {
    available = function()
      return true
    end,
  }
  package.loaded["lib.nvim.fs.fast"] = {
    list = function(_, _, on_batch, on_done)
      listings[#listings + 1] = { batch = on_batch, done = on_done }
      return function() end
    end,
  }
  package.loaded["lib.nvim.pick"] = {
    list = function(opts)
      offered[#offered + 1] = vim.tbl_map(function(item)
        return item.file or item.url
      end, opts.items)
    end,
  }
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false } })

  ---@param done fun(): boolean
  local function await(done)
    H.ok(vim.wait(5000, done, 10), "the listing is answered")
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    H.write(dir .. "/a.png", "x")
    local function answer(listing)
      listing.batch({ dir .. "/a.png", dir .. "/notes.txt" })
      listing.done(true)
    end

    -- ── the call returns, the picker comes with the answer ─────────────────
    browse.open("path", dir)
    H.eq(#listings, 1, "the helper lists")
    H.eq(#offered, 0, "no picker before it has")
    answer(listings[1])
    await(function()
      return #offered == 1
    end)
    H.eq(table.concat(offered[1], ","), dir .. "/a.png", "the images of the listing")

    -- ── the user has gone elsewhere: no picker over them ───────────────────
    browse.open("path", dir)
    vim.cmd("new")
    said = {}
    answer(listings[2])
    await(function()
      return #said == 1
    end)
    H.contains(said[1], "1 image(s) below", "what was found is said")
    H.eq(#offered, 1, "no picker")
    vim.cmd("close!")

    -- ── only the newest search is answered ─────────────────────────────────
    browse.open("path", dir)
    browse.open("path", dir)
    said = {}
    answer(listings[3])
    vim.wait(100)
    H.eq(#offered + #said, 1, "the older listing is dropped")
    answer(listings[4])
    await(function()
      return #offered == 2
    end)

    -- ── a listing that fails: walked instead ───────────────────────────────
    local found
    browse.scan_async(dir, function(paths)
      found = paths
    end)
    listings[5].done(false)
    H.eq(found, nil, "never before the call that asked has returned")
    await(function()
      return found ~= nil
    end)
    H.eq(table.concat(found, ","), dir .. "/a.png", "walk answers")
  end)

  package.loaded["lib.nvim.fs.helper"], package.loaded["lib.nvim.fs.fast"] = real.helper, real.fast
  package.loaded["lib.nvim.pick"], vim.notify = real.pick, real.notify
  config.setup(nil)
  if not passed then error(failure, 0) end
end
