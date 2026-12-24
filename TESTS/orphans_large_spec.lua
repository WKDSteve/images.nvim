-- TESTS/orphans_large_spec.lua — a text file that is too large to be read as a whole is searched in parts: a name is
-- found wherever it stands, no part is larger than it has to be, and one that cannot be read ends the search.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local root = index.norm(vim.uv.fs_realpath(base) or base)
  local function write(rel, text)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text or "x")
    fd:close()
    return path
  end
  write(".git/config", "[core]\n")
  write("docs/doc.md", "nothing\n")
  write("other/assets/pic.png") -- of the same name, for a link that leads there
  -- 64 characters that a URL encodes with six bytes each
  local long = ("Ö"):rep(64) .. ".png"
  for _, name in ipairs({ "pic.png", long, "left.png" }) do
    write("docs/assets/" .. name)
  end

  ---@return string list
  ---@return Images.OrphanIndex.Result result
  local function found()
    index.clear_cache(root)
    local result = index.scan_sync(root)
    local out = {}
    for path in pairs(result.orphans) do
      out[#out + 1] = vim.fs.basename(path)
    end
    table.sort(out)
    return table.concat(out, "|"), result
  end
  local all = "left.png|pic.png|" .. long
  H.eq((found()), all, "fixture: nothing is linked")

  local STEP = 256 * 1024 -- how far one part is from the next
  local max = index.MAX_DOC_BYTES
  local read, open = vim.uv.fs_read, vim.uv.fs_open
  local ran, failure = pcall(function()
    for _, limit in ipairs({ 1000, max }) do -- in parts, and in one piece as before: the same answers
      index.MAX_DOC_BYTES = limit
      local how = limit == max and " (as a whole)" or " (in parts)"

      -- ── a name on the border of two parts, at every place of it ───────────
      for shift = 0, 8 do
        local path = write("data.csv", ("x"):rep(STEP - shift) .. "pic.png" .. ("x"):rep(STEP))
        H.eq((found()), "left.png|" .. long, ("%d bytes before the border%s"):format(shift, how))
        vim.uv.fs_unlink(path)
      end
      local encoded = vim.uri_encode(long)
      H.eq(#encoded, 64 * 6 + 4, "fixture")
      for _, shift in ipairs({ 1, 6, 200, #encoded - 1, #encoded }) do
        local path = write("data.csv", ("x"):rep(2 * STEP - shift) .. encoded .. ("x"):rep(STEP))
        H.eq((found()), "left.png|pic.png", ("encoded, %d bytes before the border%s"):format(shift, how))
        vim.uv.fs_unlink(path)
      end
      local wide = ("pic.png"):gsub(".", "%0\0")
      for _, shift in ipairs({ 0, 2, 7, 12 }) do -- UTF-16, also with the border inside a character
        local path =
          write("data.csv", "\255\254" .. ("x\0"):rep((STEP - 2) / 2 - math.floor(shift / 2)) .. wide .. ("x\0"):rep(STEP))
        H.eq((found()), "left.png|" .. long, ("UTF-16, %d bytes before the border%s"):format(shift, how))
        vim.uv.fs_unlink(path)
      end
      -- what belongs to a command stands far behind it
      for _, shift in ipairs({ 5, 40, 3000 }) do
        local options = ("[width=5cm,%s]"):format(("a"):rep(3000))
        local path =
          write("data.csv", ("x"):rep(STEP - shift) .. "\\includegraphics" .. options .. "{img/pic}" .. ("x"):rep(STEP))
        H.eq((found()), "left.png|" .. long, ("the argument of a command, %d bytes%s"):format(shift, how))
        vim.uv.fs_unlink(path)
      end
      -- at the very end, and nowhere
      local path = write("data.csv", ("x"):rep(3 * STEP) .. "pic.png")
      H.eq((found()), "left.png|" .. long, "the last bytes" .. how)
      write("data.csv", ("x"):rep(3 * STEP) .. "pic.pn")
      H.eq((found()), all, "not there" .. how)
      vim.uv.fs_unlink(path)
    end

    -- ── a document of that size: the name is enough, whatever the link means ──
    for _, name in ipairs({ "large.md", "large.html" }) do
      for text, expected in pairs({
        ["![](../other/assets/pic.png)"] = "left.png|" .. long,
        ["![](img/pic)"] = "left.png|" .. long, -- Pandoc adds the extension
        ["nothing"] = all,
      }) do
        index.MAX_DOC_BYTES = 1000
        local path = write("docs/" .. name, text .. "\n" .. ("x"):rep(2000))
        H.eq((found()), expected, name .. ": " .. text)
        index.MAX_DOC_BYTES = max
        if text:find("other", 1, true) then H.eq((found()), all, "fixture: a smaller one says where its link leads") end
        vim.uv.fs_unlink(path)
      end
    end

    -- ── never more than one part at a time, and nothing stays open ───────────
    index.MAX_DOC_BYTES = 1000
    local data = write("data.csv", ("x"):rep(5 * STEP))
    local largest, opened, closed = 0, 0, 0
    local close = vim.uv.fs_close
    ---@diagnostic disable: duplicate-set-field
    vim.uv.fs_read = function(fd, size, at)
      largest = math.max(largest, size)
      return read(fd, size, at)
    end
    vim.uv.fs_open = function(...)
      opened = opened + 1
      return open(...)
    end
    vim.uv.fs_close = function(...)
      closed = closed + 1
      return close(...)
    end
    local searched, list = pcall(found)
    vim.uv.fs_read, vim.uv.fs_open, vim.uv.fs_close = read, open, close
    H.ok(searched, tostring(list))
    H.eq(list, all)
    H.ok(largest > STEP and largest < 2 * STEP, "the largest read: " .. largest)
    H.ok(opened > 5 and opened == closed, ("%d opened, %d closed"):format(opened, closed))

    -- ── a part that cannot be read: nothing is called unused ──────────────────
    for what, broken in pairs({
      ["an error"] = function()
        return nil, "EIO", "EIO"
      end,
      ["fewer bytes, as from a file that was cut"] = function(fd, size, at)
        return read(fd, size - 1, at)
      end,
    }) do
      vim.uv.fs_read = function(fd, size, at)
        if (at or 0) == 3 * STEP then return broken(fd, size, at) end
        return read(fd, size, at)
      end
      local answered, names, result = pcall(found)
      vim.uv.fs_read = read
      H.ok(answered, tostring(names))
      H.eq(names, "", what .. ": nothing is offered")
      H.eq(result.partial, true, what)
      H.contains(result.reason or "", "file not readable: " .. data, what)
    end
    ---@diagnostic enable: duplicate-set-field
    H.eq((found()), all, "readable again")
  end)
  vim.uv.fs_read, vim.uv.fs_open = read, open
  index.MAX_DOC_BYTES = max
  vim.fn.delete(root, "rf")
  H.ok(ran, tostring(failure))
end
