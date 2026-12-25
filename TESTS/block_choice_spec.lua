-- TESTS/block_choice_spec.lua — which way a view shows a picture: the picture itself, block graphics, or neither where
-- the terminal cannot draw and there is nothing to stand in. And the gallery window as block graphics: its grid and
-- its title.
--
-- The windows are real, what goes to the terminal is recorded and ImageMagick is a stand-in that answers when the spec
-- says so. What the blocks of zen look like: zen_blocks_spec.lua.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local images, board, zen = require("images"), require("images.board"), require("images.zen")
  local redact, compare = require("images.redact"), require("images.compare")
  local terminal, blocks, anchor = require("images.terminal"), require("images.blocks"), require("images.anchor")
  local canvas, gallery, config = require("images.canvas"), require("images.gallery"), require("images.config")
  local proc = require("images.proc")
  local real = {
    draw = terminal.draw,
    draw_many = terminal.draw_many,
    can_draw = terminal.available,
    capability = terminal.capability,
    available = blocks.available,
    sample = blocks.sample_file,
    has_magick = proc.has_magick,
    anchor = anchor.draw,
    notify = vim.notify,
    kit = package.loaded["ui.kit"],
    lines = vim.o.lines,
    columns = vim.o.columns,
  }
  local cwd = vim.fn.getcwd()
  local drawn, wishes, said, handle = 0, {}, {}, nil
  local capable, stand_in = false, true

  terminal.available = function()
    return true
  end
  terminal.draw = function()
    drawn = drawn + 1
    return true
  end
  terminal.draw_many = function(placements)
    drawn = drawn + #placements
    return #placements, {}
  end
  anchor.draw = function()
    drawn = drawn + 1
    return true
  end
  terminal.capability = function()
    return capable and { ok = true } or { ok = false, reason = "a test terminal" }
  end
  blocks.available = function()
    return stand_in
  end
  -- `redact` asks for ImageMagick before it opens: the same answer on every machine, and nothing here starts it.
  proc.has_magick = function()
    return stand_in
  end
  blocks.sample_file = function(picture, cols, rows, done)
    wishes[#wishes + 1] = { picture = picture, cols = cols, rows = rows, done = done }
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  package.loaded["ui.kit"] = {
    compare = function(opts)
      handle = require("lib.nvim.ui.kit.compare").open(opts)
      return handle
    end,
  }

  local function reset()
    board.close()
    zen.close()
    images.clear()
    vim.wait(30)
    require("images.guard").reset()
    drawn, wishes, said = 0, {}, {}
  end
  ---@param fallback boolean|nil `display.ascii_fallback.enabled`
  local function setup(fallback)
    config.setup({ display = { terminal_probe = false, ascii_fallback = { enabled = fallback ~= false } } })
  end
  --- Answer every sample that is asked for, also those that waited for a free place.
  local function sample_all()
    local next_one = 1
    vim.wait(500, function()
      while wishes[next_one] do
        local wish = wishes[next_one]
        next_one = next_one + 1
        wish.done(("\100"):rep(blocks.frame_bytes(wish.cols, wish.rows)))
      end
      return false
    end, 5)
  end
  ---@return string
  local function title()
    local of_window = vim.api.nvim_win_get_config(0).title
    return type(of_window) == "table" and of_window[1][1] or ""
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(dir)
    vim.o.lines, vim.o.columns = 40, 120
    local files = {}
    for i, size in ipairs({ { 640, 360 }, { 200, 400 }, { 300, 300 }, { 800, 200 }, { 320, 240 } }) do
      files[i] = ("%s/%d.png"):format(dir, i)
      H.write(files[i], require("images.testcard").build(size[1], size[2]))
    end
    local one = files[1]

    -- ── a terminal that draws: the picture itself ──────────────────────────
    capable = true
    setup()
    H.ok(images.gallery({ one, files[2] }), "gallery")
    H.falsy(board.is_open(), "... straight on the terminal")
    H.eq(drawn, 2, "... both pictures")
    H.eq(#wishes, 0, "... no blocks")
    reset()
    H.ok(zen.open(one), "zen")
    vim.wait(500, function()
      return drawn > 0
    end, 5)
    H.eq(drawn, 1, "... the picture")
    H.eq(#wishes, 0, "... no blocks")
    reset()

    -- ── no pictures there, ImageMagick here: block graphics ────────────────
    capable = false
    H.ok(images.gallery(files), "gallery")
    H.ok(board.is_open(), "... a window")
    vim.wait(30)
    sample_all()
    H.eq(drawn, 0, "... nothing to the terminal")
    H.eq(#wishes, 5, "... every picture sampled")

    -- the grid is that of gallery.layout, each picture in its tile above the name
    local function grid(label)
      local width, height = vim.api.nvim_win_get_width(0), vim.api.nvim_win_get_height(0)
      local places = gallery.layout(files, {
        gap = config.get().display.gallery_gap,
        top = 0,
        left = 0,
        width = width,
        height = height,
      })
      H.eq(#places, 5, label .. ": room for all")
      for i, place in ipairs(places) do
        local want =
          canvas.fit_box(files[i], { row_off = place.row, col_off = place.col, cols = place.cols, rows = place.rows - 1 })
        local ns = vim.api.nvim_create_namespace("images.canvas.board." .. i)
        local marks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
        H.ok(#marks > 0, label .. ": tile " .. i .. " is painted")
        local cols = 0
        for _, mark in ipairs(marks) do
          if mark[2] == marks[1][2] then cols = cols + vim.fn.strdisplaywidth(mark[4].virt_text[1][1]) end
        end
        H.eq(
          ("%d,%d %dx%d"):format(marks[1][2], marks[1][4].virt_text_win_col, cols, marks[#marks][2] - marks[1][2] + 1),
          ("%d,%d %dx%d"):format(want.row_off, want.col_off, want.cols, want.rows),
          label .. ": tile " .. i
        )
      end
    end
    grid("as opened")
    H.eq(title(), " 5 pictures, as block graphics: a test terminal ", "the title says what it is, and why")
    H.eq(#said, 0, "no warning about the terminal beside it")

    vim.o.columns, vim.o.lines = 40, 34
    vim.api.nvim_exec_autocmds("VimResized", {})
    vim.wait(30)
    sample_all()
    grid("in another size")
    H.contains(title(), "block graphics", "a narrow window still says it")
    H.contains(title(), "…", "... cut to the width")
    H.ok(vim.fn.strdisplaywidth(title()) <= vim.api.nvim_win_get_width(0), "... and no wider")
    vim.o.columns, vim.o.lines = 120, 40
    reset()

    H.ok(zen.open(one), "zen")
    vim.wait(30)
    H.eq(#wishes, 1, "... samples the picture")
    sample_all()
    H.eq(drawn, 0, "... nothing to the terminal")
    reset()

    -- ── neither: the picture is tried, and a sentence says why it may fail ─
    for label, case in pairs({ ["no ImageMagick"] = { false, true }, ["switched off"] = { true, false } }) do
      stand_in = case[1]
      setup(case[2])
      H.ok(images.gallery({ one, files[2] }), label .. ": gallery")
      H.falsy(board.is_open(), label .. ": ... no window of blocks")
      H.eq(drawn, 2, label .. ": ... the pictures are tried")
      H.eq(#wishes, 0, label .. ": ... nothing sampled")
      H.contains(table.concat(said, " "), "a test terminal", label .. ": ... and why they may not show")
      reset()
      H.ok(zen.open(one), label .. ": zen")
      vim.wait(500, function()
        return drawn > 0
      end, 5)
      H.eq(drawn, 1, label .. ": ... the picture is tried")
      H.eq(#wishes, 0, label .. ": ... nothing sampled")
      H.contains(table.concat(said, " "), "a test terminal", label .. ": ... and why")
      reset()
    end

    -- ── redact and compare: never blocks, the real picture or nothing ──────
    stand_in = true
    setup()
    H.ok(redact.open(one), "redact")
    vim.wait(500, function()
      return drawn > 0
    end, 5)
    H.ok(drawn > 0, "... the picture itself is tried")
    H.eq(#wishes, 0, "... no blocks to mark boxes on")
    H.contains(table.concat(said, " "), "no block graphics", "... and it says so")
    redact.close()
    reset()

    vim.cmd.cd(vim.fn.fnameescape(dir))
    compare.open("cwd")
    handle.mark()
    handle.move(1)
    handle.confirm()
    vim.wait(100)
    H.ok(drawn >= 2, "compare: the pictures themselves are tried")
    H.eq(#wishes, 0, "... no blocks")
    H.contains(table.concat(said, " "), "no block graphics", "... and it says so")
  end)
  if handle then pcall(handle.close) end
  vim.cmd.stopinsert()
  redact.close()
  reset()
  vim.cmd.cd(vim.fn.fnameescape(cwd))
  terminal.draw, terminal.draw_many, terminal.available = real.draw, real.draw_many, real.can_draw
  terminal.capability, anchor.draw, vim.notify = real.capability, real.anchor, real.notify
  blocks.available, blocks.sample_file = real.available, real.sample
  proc.has_magick = real.has_magick
  package.loaded["ui.kit"] = real.kit
  vim.o.lines, vim.o.columns = real.lines, real.columns
  config.setup(nil)
  if not passed then error(failure, 0) end
end
