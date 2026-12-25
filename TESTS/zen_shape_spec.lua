-- TESTS/zen_shape_spec.lua — `:Image zen` on a picture whose header has no size (an SVG): ImageMagick is asked in the
-- background, and the editor goes on meanwhile.
--
-- The windows are real. ImageMagick is a stand-in that answers when the spec says so, the terminal one that counts.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local zen, info, config = require("images.zen"), require("images.info"), require("images.config")
  local terminal, blocks, proc = require("images.terminal"), require("images.blocks"), require("images.proc")
  local drawable = require("images.drawable")
  local real = {
    collect = info.collect,
    collect_async = info.collect_async,
    known = info.known,
    draw = terminal.draw,
    can_draw = terminal.available,
    capability = terminal.capability,
    available = blocks.available,
    sample = blocks.sample_file,
    has_magick = proc.has_magick,
    ready = drawable.ready,
  }
  local asked, drawn, samples = {}, {}, {}

  -- what is remembered: asked for without a process
  H.tmpdir(function(dir)
    H.write(dir .. "/x.png", require("images.testcard").build(64, 36))
    proc.has_magick = function()
      return false
    end
    H.eq(info.known(dir .. "/x.png"), nil, "nothing is known before somebody asked")
    info.collect(dir .. "/x.png")
    H.eq((info.known(dir .. "/x.png") or {}).width, 64, "then it is")
    H.eq(info.known(dir .. "/none.png"), nil, "no file, no answer")
  end)

  proc.has_magick = function()
    return true
  end
  drawable.ready = function() -- converted before; what happens otherwise: svg_background_spec.lua
    return true
  end
  info.collect = function()
    error("the editor waits for ImageMagick")
  end
  info.collect_async = function(path, done)
    asked[#asked + 1] = { name = vim.fs.basename(path), answer = done }
  end
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  terminal.draw = function(path)
    drawn[#drawn + 1] = vim.fs.basename(path)
    return true
  end
  config.setup({ display = { assume_supported = true, terminal_probe = false } })

  --- The names of the pictures drawn since the last call.
  local function shown()
    vim.wait(30)
    local names = table.concat(drawn, " ")
    drawn = {}
    return names
  end
  local function size(win)
    return ("%dx%d"):format(vim.api.nvim_win_get_width(win), vim.api.nvim_win_get_height(win))
  end
  local function text()
    local out = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      local chunk = (mark[4].virt_text or {})[1]
      if chunk then out[#out + 1] = chunk[1] end
    end
    return table.concat(out, "\n")
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    for _, name in ipairs({ "d", "e" }) do
      H.write(("%s/%s.svg"):format(dir, name), '<svg xmlns="http://www.w3.org/2000/svg"/>')
    end
    H.write(dir .. "/a.png", require("images.testcard").build(640, 360))
    local d, e, a = dir .. "/d.svg", dir .. "/e.svg", dir .. "/a.png"

    -- ── the window is there, the picture comes with its size ───────────────
    H.ok(zen.open(d), "an SVG opens")
    local win = assert(zen.win())
    local before = size(win)
    H.eq(#asked, 1, "its size is asked for in the background")
    H.contains(text(), "drawing", "the window says that something is coming")
    vim.api.nvim_exec_autocmds("TabEnter", {})
    H.eq(#asked, 1, "... once")
    H.eq(shown(), "", "nothing is drawn into a window of the wrong shape")
    asked[1].answer({ width = 100, height = 400 })
    H.ok(vim.api.nvim_win_get_width(win) < vim.api.nvim_win_get_height(win) * 2, "the window takes the shape")
    H.ok(size(win) ~= before, "... which is another one")
    H.eq(shown(), "d.svg", "the picture is drawn, once")
    H.eq(text(), "", "nothing is left of the note")
    zen.resize(-1)
    H.eq(shown(), "d.svg", "another size")
    H.ok(vim.api.nvim_win_get_width(win) < vim.api.nvim_win_get_height(win) * 2, "... in the same shape")
    H.eq(#asked, 1, "... nobody is asked again")

    -- ── no size to be had ──────────────────────────────────────────────────
    zen.open(e)
    asked[2].answer(nil, "no delegate")
    H.eq(shown(), "e.svg", "the picture is drawn all the same")
    vim.api.nvim_exec_autocmds("TabEnter", {})
    H.eq(#asked, 2, "... and nobody asked again")

    -- ── late answers ───────────────────────────────────────────────────────
    asked = {}
    zen.open(d, { list = { d, a, e }, index = 1 })
    zen.page(1)
    H.eq(shown(), "a.png", "the page is turned meanwhile")
    local at = size(assert(zen.win()))
    asked[1].answer({ width = 100, height = 400 })
    H.eq(size(assert(zen.win())), at, "the answer is not for this picture")
    H.eq(shown(), "", "... and draws nothing")
    zen.page(-1)
    zen.page(1)
    zen.page(-1)
    H.eq(#asked, 3, "back and forth: each time it is asked anew")
    asked[2].answer({ width = 400, height = 100 })
    H.eq(shown(), "", "the older answer is nobody's")
    asked[3].answer({ width = 100, height = 400 })
    H.eq(shown(), "d.svg", "the last one counts")

    asked = {}
    zen.open(e)
    zen.close()
    asked[1].answer({ width = 100, height = 400 })
    H.eq(shown(), "", "closed: nothing is drawn")

    zen.open(e)
    win = assert(zen.win())
    before = size(win)
    local function label(name)
      local of_window = vim.api.nvim_win_get_config(win)[name]
      return type(of_window) == "table" and vim.trim((of_window[1] or { "" })[1]) or of_window or ""
    end
    H.eq(label("title"), "e.svg", "the frame names the picture")
    H.contains(label("footer"), "help", "... and the key for the list of keys")
    vim.cmd("enew!")
    asked[2].answer({ width = 100, height = 400 })
    H.eq(shown(), "", "the window shows another buffer: nothing is drawn over it")
    H.eq(size(win), before, "... and it keeps its size")
    H.eq(label("title"), "", "... without the name of the picture")
    H.eq(label("footer"), "", "... and without a key that is gone")
    vim.api.nvim_win_close(win, true)

    -- ── block graphics ─────────────────────────────────────────────────────
    terminal.capability = function()
      return { ok = false, reason = "a test" }
    end
    blocks.available = function()
      return true
    end
    blocks.sample_file = function(_, cols, rows)
      samples[#samples + 1] = { cols = cols, rows = rows }
    end
    config.setup({ display = { terminal_probe = false } })
    asked = {}
    zen.open(d)
    vim.wait(30)
    H.eq(#samples, 0, "no blocks before the shape is known")
    asked[1].answer({ width = 100, height = 400 })
    vim.wait(30)
    H.eq(#samples, 1, "then they are sampled")
    H.ok(samples[1].cols < samples[1].rows * 2, "... in the shape of the picture")
    zen.close()

    -- ── asked before ───────────────────────────────────────────────────────
    info.known = function()
      return { width = 100, height = 400 }
    end
    zen.open(d)
    H.eq(#asked, 1, "a size that is remembered is not asked for")
    win = assert(zen.win())
    H.ok(vim.api.nvim_win_get_width(win) < vim.api.nvim_win_get_height(win) * 2, "the window has its shape at once")
  end)
  zen.close()
  info.collect, info.collect_async, info.known = real.collect, real.collect_async, real.known
  terminal.draw, terminal.available, terminal.capability = real.draw, real.can_draw, real.capability
  drawable.ready = real.ready
  blocks.available, blocks.sample_file, proc.has_magick = real.available, real.sample, real.has_magick
  require("images.guard").reset()
  config.setup(nil)
  if not passed then error(failure, 0) end
end
