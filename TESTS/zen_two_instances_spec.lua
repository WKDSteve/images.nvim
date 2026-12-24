-- TESTS/zen_two_instances_spec.lua — two Neovims show the same part of the same picture.
--
-- The second one is the module loaded again under another process id. Both use one cache folder, as they do
-- in reality; the terminal, ImageMagick and the clipboard are replaced.

---@param H table harness from TESTS/harness.lua
return function(H)
  local anchor, convert, terminal = require("images.anchor"), require("images.convert"), require("images.terminal")
  local proc = require("images.proc")
  require("images.config").setup(nil)
  local COPY = "lib.nvim.cross.copy_image_to_clipboard"
  local real = {
    draw = anchor.draw,
    crop = convert.crop,
    capability = terminal.capability,
    has = proc.has_magick,
    pid = vim.uv.os_getpid,
    copy = package.loaded[COPY],
    zen = package.loaded["images.zen"],
  }

  local ok, failure = pcall(H.tmpdir, function(dir)
    ---@diagnostic disable-next-line: duplicate-set-field
    anchor.draw = function() end
    terminal.capability = function()
      return { ok = true }
    end
    proc.has_magick = function()
      return true
    end
    package.loaded[COPY] = function(_, on_done)
      on_done(true)
    end
    local cut ---@type string[]
    local names, expected = {}, {} ---@type string[], string[]
    ---@diagnostic disable-next-line: duplicate-set-field
    convert.crop = function(from, geometry, out, _, on_done)
      local version = require("images.cache").version(assert(vim.uv.fs_stat(from)))
      if vim.fn.has("nvim-0.12") == 1 then
        names[#names + 1] = vim.fs.basename(out):match("(%x+)%-%d+%.png$")
        expected[#expected + 1] = vim.fn.sha256(table.concat({ from, version, geometry }, "\0"))
      end
      vim.fn.mkdir(vim.fs.dirname(out), "p")
      H.write(out, "crop")
      cut[#cut + 1] = out
      on_done(out)
    end

    local shot = dir .. "/shot.png"
    local fd = assert(io.open(shot, "wb"))
    fd:write(require("images.testcard").build(600, 300))
    fd:close()

    --- Zoom, copy the part, select a part of it: one Neovim.
    ---@param pid integer
    ---@return string[] files what it cut
    local function instance(pid)
      cut = {}
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.uv.os_getpid = function()
        return pid
      end
      package.loaded["images.zen"] = nil
      local zen = require("images.zen")
      H.ok(zen.open(shot), "zen opens")
      H.ok(zen.zoom(2), "zooms")
      H.ok(zen.yank(), "copies")
      H.ok(zen.open_selection(nil, { x = 10, y = 10, w = 50, h = 50 }), "opens a selection")
      zen.close()
      return cut
    end

    local first = instance(1001)
    H.eq(#first, 3, "a zoomed view, a copy and a selection")
    -- 0.11 cannot hash such a key itself (E976), any name will do there; from 0.12 on it stays this one
    H.eq(#expected, vim.fn.has("nvim-0.12") * 3, "from 0.12 on all three names are compared")
    H.eq(table.concat(names, " "), table.concat(expected, " "), "a part's file is named after vim.fn.sha256 of its key")
    local second = instance(1002)
    H.eq(#second, 3, "the same in the second one")

    -- the second one ends (its autocmd is the one registered last)
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "images.zen.crops" })
    local lost, left = {}, {}
    for _, path in ipairs(first) do
      if not vim.uv.fs_stat(path) then lost[#lost + 1] = vim.fs.basename(path):match("^%a+%-") or "zoomed view" end
    end
    for _, path in ipairs(second) do
      if vim.uv.fs_stat(path) then left[#left + 1] = vim.fs.basename(path) end
    end
    H.eq(table.concat(lost, ", "), "", "the first one still has its files")
    H.eq(table.concat(left, ", "), "", "the second one took its own with it")
  end)

  vim.uv.os_getpid = real.pid
  anchor.draw, convert.crop, terminal.capability = real.draw, real.crop, real.capability
  proc.has_magick = real.has
  package.loaded[COPY], package.loaded["images.zen"] = real.copy, real.zen
  if not ok then error(failure, 0) end
end
