-- TESTS/zen_remote_spec.lua — `:Image zen` on pictures from the net, and paging through a document's pictures.
--
-- `images.remote.fetch` is a stand-in that answers when the spec says so (its own rules: remote_spec.lua,
-- remote_download_spec.lua). Windows, keys and texts are real; what goes to the terminal is counted.

---@diagnostic disable: duplicate-set-field

---@param H table harness from TESTS/harness.lua
return function(H)
  local zen, remote, terminal = require("images.zen"), require("images.remote"), require("images.terminal")
  local convert, config = require("images.convert"), require("images.config")
  local real = {
    fetch = remote.fetch,
    draw = terminal.draw,
    can_draw = terminal.available,
    crop = convert.crop,
    notify = vim.notify,
    has_magick = require("images.proc").has_magick,
  }

  local asked, drawn, said, crops = {}, {}, {}, {}
  remote.fetch = function(url, on_done)
    local call = { url = url, answer = on_done }
    asked[#asked + 1] = call
    return {
      cancel = function()
        call.cancelled = true
      end,
    }
  end
  terminal.available = function() -- nothing is really sent, so Neovim 0.11, which cannot, checks all of this too
    return true
  end
  terminal.draw = function(path)
    drawn[#drawn + 1] = path
    return true
  end
  convert.crop = function(_, _, out, _, done)
    crops[#crops + 1] = function(ok)
      if ok then H.write(out, "crop") end
      done(ok and out or nil, "no delegate")
    end
  end
  require("images.proc").has_magick = function()
    return true
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  local function setup(enabled)
    config.setup({ display = { assume_supported = true, terminal_probe = false, remote = { enabled = enabled } } })
  end
  setup(true)

  --- What is written over the window's cells.
  local function text()
    local ns, out = vim.api.nvim_create_namespace("images.zen.note"), {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
      out[#out + 1] = mark[4].virt_text[1][1]
    end
    return table.concat(out, "\n")
  end
  local function title()
    local config_title = vim.api.nvim_win_get_config(0).title
    return type(config_title) == "table" and config_title[1][1] or tostring(config_title)
  end
  local function press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
  end
  --- The pictures drawn once everything queued has run.
  local function settled()
    vim.wait(30)
    return drawn
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    dir = vim.fs.normalize(assert(vim.uv.fs_realpath(dir))) -- /tmp is a link on macOS, a buffer has the real folder
    local testcard = require("images.testcard")
    H.write(dir .. "/a.png", testcard.build(640, 360))
    H.write(dir .. "/b.png", testcard.build(200, 400))
    H.write(dir .. "/copy.png", testcard.build(800, 200)) -- what lies in the cache
    local URL = "https://user:pw@h.example/dir/net.png?token=s3cret"
    H.write(dir .. "/doc.md", ("![a](a.png)\n![n](%s)\n![b](b.png)\n![again](a.png)\n"):format(URL))
    local doc = vim.fn.bufadd(dir .. "/doc.md")
    vim.fn.bufload(doc)
    vim.api.nvim_set_current_buf(doc)
    local function no_secret(where)
      local all = table.concat({ text(), title(), table.concat(said, "\n") }, "\n")
      H.falsy(all:find("s3cret", 1, true) or all:find("pw", 1, true), where .. ": no password or token in sight: " .. all)
    end

    -- ── turning pages asks nobody ──────────────────────────────────────────
    vim.api.nvim_win_set_cursor(0, { 1, 6 })
    H.ok(zen.open(), "zen on the first picture")
    local win = zen.win()
    settled()
    drawn = {}
    press("n")
    H.eq(zen.win(), win, "the same window")
    H.eq(#settled(), 0, "a picture from the net is not drawn")
    H.contains(text(), "https://h.example/dir/net.png", "its address stands there")
    H.contains(text(), "<CR> loads it", "... and the key that loads it")
    H.contains(title(), "net.png", "the title names it")
    H.contains(title(), "picture 2 of 3", "... and the place in the document, each picture once")
    no_secret("placeholder")
    press("n")
    H.eq(settled()[1], dir .. "/b.png", "the next picture is drawn")
    H.eq(text(), "", "... and the placeholder is gone")
    press("n")
    H.eq(settled()[2], dir .. "/a.png", "round the end")
    press("2n")
    press("p")
    press("p")
    press("5p")
    H.eq(#asked, 0, "back and forth over it: not one request")
    drawn = {}
    settled()

    -- ── the old picture does not come after its page was turned ────────────
    -- zen on a.png again; both keys in one tick, before the queued draw runs
    while not title():find("picture 1", 1, true) do
      press("n")
    end
    settled()
    drawn = {}
    vim.api.nvim_exec_autocmds("TabEnter", {}) -- queues a draw of a.png
    press("n")
    H.eq(#settled(), 0, "no late a.png over the placeholder")

    -- ── nothing to do there but load ───────────────────────────────────────
    for _, key in ipairs({ "+", "v", "gs", "gy", "l", "0" }) do
      press(key)
    end
    H.eq(#crops + #asked, 0, "zoom, select, save, copy: nothing is cut or asked for")
    H.falsy(zen.selection(), "... or selected")

    -- ── <CR> loads, the answer fills the window ────────────────────────────
    press("<CR>")
    H.eq(#asked, 1, "<CR> asks once")
    H.eq(asked[1].url, URL, "... for exactly this picture")
    H.contains(text(), "loading", "the window says so")
    press("<CR>")
    H.eq(#asked, 1, "<CR> again asks no second time")
    asked[1].answer(dir .. "/copy.png")
    H.eq(settled()[1], dir .. "/copy.png", "the loaded picture is drawn")
    H.eq(text(), "", "the text is gone")
    H.eq(vim.api.nvim_buf_line_count(0), 1, "... with the lines it sat on: nothing to scroll under the picture")
    H.contains(title(), "net.png", "the title still names the picture, not the copy in the cache")
    no_secret("loaded")

    -- the copy is no original
    said = {}
    press("+")
    crops[1](true)
    press("gs")
    H.eq(#crops, 1, "gs cuts nothing out of the cache")
    H.contains(said[1] or "", "picture from the net", "... and says why")
    no_secret("gs")

    -- ── turned away, back: a placeholder again, no request ─────────────────
    press("n")
    press("p")
    H.contains(text(), "<CR> loads it", "loaded before or not, coming back asks nobody")
    H.eq(#asked, 1, "... really nobody")

    -- ── the page is turned while it loads ──────────────────────────────────
    press("<CR>")
    press("n")
    H.ok(asked[2].cancelled, "turning the page stops the download")
    settled()
    drawn = {}
    asked[2].answer(dir .. "/copy.png")
    H.eq(#settled(), 0, "a late answer changes nothing")
    H.contains(title(), "b.png", "... the picture asked for last stays")

    -- ── a failure, and another try ─────────────────────────────────────────
    press("p")
    press("<CR>")
    asked[3].answer(nil, "download failed: 404")
    H.contains(text(), "download failed: 404", "the reason stands in the window")
    H.contains(text(), "<CR> tries again", "... with the key for another try")
    press("<CR>")
    H.eq(#asked, 4, "which asks again")

    -- ── closed while it loads ──────────────────────────────────────────────
    press("q")
    H.falsy(zen.is_open(), "q closes")
    H.ok(asked[4].cancelled, "... and stops the download")
    drawn, said = {}, {}
    asked[4].answer(dir .. "/copy.png")
    asked[4].answer(nil, "too late")
    H.eq(#settled(), 0, "a late answer draws nothing")
    H.falsy(zen.is_open(), "... opens nothing")
    H.eq(#said, 0, "... and says nothing")

    -- ── zen on the link itself loads at once ───────────────────────────────
    asked = {}
    vim.api.nvim_win_set_cursor(0, { 2, 6 })
    H.ok(zen.open(), "zen on the link")
    H.eq(#asked, 1, "the picture was named: it is asked for")
    H.contains(text(), "loading", "the window is there at once")
    -- another window is current when the answer comes
    vim.cmd("wincmd p")
    local elsewhere = vim.api.nvim_get_current_win()
    asked[1].answer(dir .. "/copy.png")
    H.eq(settled()[1], dir .. "/copy.png", "filled in")
    H.eq(vim.api.nvim_get_current_win(), elsewhere, "the answer does not take the cursor away")
    zen.close()

    -- ── a cut that fails after the page was turned is not the new page's ───
    crops, said = {}, {}
    vim.api.nvim_win_set_cursor(0, { 1, 6 })
    zen.open()
    press("+")
    press("p")
    crops[1](false)
    settled()
    H.eq(#said, 0, "no error about a picture that is not shown any more")
    press("+")
    H.eq(#crops, 2, "zoom works on the page that is")
    zen.close()

    -- ── one picture only, and a picture that is not in the document ────────
    vim.api.nvim_buf_set_lines(doc, 0, -1, false, { "![a](a.png)" })
    vim.api.nvim_win_set_cursor(0, { 1, 6 })
    said = {}
    zen.open()
    press("n")
    H.contains(said[1] or "", "no other picture", "n says that there is none")
    zen.close()
    drawn = {}
    zen.open(dir .. "/b.png")
    settled()
    press("n")
    H.eq(settled()[2], dir .. "/a.png", "from elsewhere n goes to the document's first picture")
    zen.close()

    -- ── a host's window, a plain one: no paging ────────────────────────────
    for _, opts in ipairs({ { viewport = false }, { on_select = function() end } }) do
      zen.open(dir .. "/a.png", opts)
      H.eq(vim.fn.maparg("n", "n"), "", "n is not taken")
      H.falsy(zen.page(1), "... and page() does nothing")
      zen.close()
    end
    said = {}
    H.falsy(zen.open(URL, { on_select = function() end }), "a host gets no picture from the net")
    H.contains(said[1], "needs a file on disk", "... and says why")
    vim.bo[doc].modified = false

    -- ── a key the user gave to something else long ago stays theirs ─────────
    config.setup({
      display = { assume_supported = true, terminal_probe = false, zen = { keys = { zoom_in = "n", next = { "n", "N" } } } },
    })
    zen.open(dir .. "/a.png")
    H.contains(vim.fn.maparg("n", "n", false, true).desc, "zoom in", "n zooms, as configured")
    H.contains(vim.fn.maparg("N", "n", false, true).desc, "next picture", "... the action's other key pages")
    H.contains(vim.fn.maparg("p", "n", false, true).desc, "previous picture", "... and p too")
    zen.close()

    -- ── switched off ───────────────────────────────────────────────────────
    setup(false)
    asked, said = {}, {}
    H.falsy(zen.open(URL), "remote pictures off: no window")
    H.contains(said[1], "display.remote.enabled", "... but the option's name")
    no_secret("switched off")
    vim.api.nvim_buf_set_lines(doc, 0, -1, false, { "![a](a.png)", ("![n](%s)"):format(URL) })
    zen.open(dir .. "/a.png")
    press("n")
    H.contains(text():gsub("\n", " "), "display.remote.enabled", "reached by paging the placeholder says the same")
    H.eq(#asked, 0, "nothing was asked")
    zen.close()
    vim.bo[doc].modified = false
  end)
  zen.close()
  remote.fetch, terminal.draw, convert.crop, vim.notify = real.fetch, real.draw, real.crop, real.notify
  require("images.proc").has_magick = real.has_magick
  terminal.available = real.can_draw
  config.setup(nil)
  if not passed then error(failure, 0) end
end
