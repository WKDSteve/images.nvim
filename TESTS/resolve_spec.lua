-- TESTS/resolve_spec.lua — link detection and extension checking.
--
-- Chiefly the pure parts: `links_in_line` and `is_image` need neither a
-- filesystem nor a buffer. `to_path`'s local resolution is deliberately not
-- covered here (it needs a real filesystem); `under_cursor`'s remote branch at
-- the end is, because that is precisely what changed with `images.remote`.

---@param H table harness from TESTS/harness.lua
return function(H)
  require("images.config").setup(nil) -- defaults, for `extensions`
  local resolve = require("images.resolve")

  -- ── is_image ───────────────────────────────────────────────────────────────
  H.ok(resolve.is_image("image.png"), "png is an image")
  H.ok(resolve.is_image("IMAGE.PNG"), "the extension is checked case-insensitively")
  H.ok(resolve.is_image("a/b/c.jpeg"), "a path does not disturb the extension check")
  H.falsy(resolve.is_image("note.md"), "md is not an image")
  H.falsy(resolve.is_image("no-extension"), "without an extension, not an image")
  H.falsy(resolve.is_image("archive.png.gz"), "only the last extension counts")

  -- ── soft_require ───────────────────────────────────────────────────────────
  -- A failed `require` is not cached by Lua; asked once per scanned line it made the orphan scan of
  -- a notes tree take 20 s. A failure is remembered, a module that appears later still counts.
  do
    local name = "images_spec_absent_module"
    local asked = 0
    local loaders = package.loaders -- LuaJIT (5.1): `searchers` does not exist
    table.insert(loaders, 1, function(mod)
      if mod == name then asked = asked + 1 end
      return nil
    end)
    H.eq(resolve.soft_require(name), nil, "a missing module is nil")
    H.eq(resolve.soft_require(name), nil, "…and stays nil")
    H.eq(asked, 1, "the loaders are asked once, not on every call")
    package.preload[name] = function()
      return { preloaded = true }
    end
    local got = resolve.soft_require(name)
    H.eq(got and got.preloaded, true, "a module preloaded after the failure counts at once")
    package.preload[name], package.loaded[name] = nil, nil
    resolve.soft_require(name) -- remembered as missing again
    package.loaded[name] = { loaded = true }
    got = resolve.soft_require(name)
    H.eq(got and got.loaded, true, "a module loaded after the failure counts at once")
    package.loaded[name] = nil
    table.remove(loaders, 1)
  end

  -- ── links_in_line ──────────────────────────────────────────────────────────
  local links = resolve.links_in_line("no link here")
  H.eq(#links, 0, "a line without a link yields nothing")

  links = resolve.links_in_line("![alt](image.png)")
  H.eq(#links, 1, "an image link is recognised")
  H.eq(links[1].target, "image.png", "the target is extracted")
  H.eq(links[1].from, 1, "the range starts at the `!`")
  H.eq(links[1].to, 17, "the range ends at the closing parenthesis")

  links = resolve.links_in_line("text [doc](a.md) more ![i](b.png) end")
  H.eq(#links, 2, "several links on one line")
  H.eq(links[1].target, "a.md", "first target")
  H.eq(links[2].target, "b.png", "second target")
  H.ok(links[2].from > links[1].to, "the ranges do not overlap")

  -- The range has to span the whole link, not only the parenthesised part --
  -- otherwise the hover only fires with the cursor to the right of the `]`.
  links = resolve.links_in_line("![description](x.png)")
  local inside_alt = 5 -- somewhere inside the alt text
  H.ok(inside_alt >= links[1].from and inside_alt <= links[1].to, "the alt text counts as part of the link")

  -- Paths with spaces and subdirectories.
  links = resolve.links_in_line("![](assets/my image.png)")
  H.eq(links[1].target, "assets/my image.png", "spaces in the target survive")

  -- Parentheses, angle brackets and a title: none of them cuts the file name short.
  if not package.loaded["markdown.core.link_scan"] then
    for line, want in pairs({
      ["![](assets/shot (1).png)"] = "assets/shot (1).png",
      ["![x](a(b).png) tail )"] = "a(b).png",
      ["![](<assets/shot (1).png>)"] = "assets/shot (1).png",
      ["![](<a).png>)"] = "a).png",
      ['![](assets/größe.png "a title")'] = "assets/größe.png",
      ["![](my image.png 'a title')"] = "my image.png",
      ["![](a.png (a title))"] = "a.png",
      ["![](open(.png)"] = "open(.png",
    }) do
      links = resolve.links_in_line(line)
      H.eq(#links, 1, "one link in " .. line)
      H.eq(links[1].target, want, "the target of " .. line)
      H.ok(resolve.is_image(links[1].target), "...is an image: " .. line)
    end
    links = resolve.links_in_line("![](shot (1).png) and ![](b.png)")
    H.eq(links[1].to, 17, "the range ends at the link's own parenthesis")
    H.eq(links[2].target, "b.png", "...and the next link is found")
  end

  -- Nested brackets in the alt text must not break detection.
  links = resolve.links_in_line("![a [b] c](d.png)")
  H.eq(#links, 1, "brackets in the alt text do not break detection")
  H.eq(links[1].target, "d.png", "…and the target is still correct")

  -- ── under_cursor: a remote link yields the URL itself, without any network ─
  -- The only part of under_cursor covered here (see the header comment) --
  -- because it is the one place whose behaviour changed for images.remote: a
  -- remote target is passed through rather than discarded as "not found" like
  -- any other unresolvable path.
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "![remote](https://example.com/photo.jpg)" })
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { 1, 5 })
  local target, err = resolve.under_cursor()
  H.ok(target ~= nil, "a remote link is recognised as a target: " .. tostring(err))
  H.eq(target and target.path, "https://example.com/photo.jpg", "path is the URL itself, not nil")
  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  -- ── HTML targets via markdown.nvim ───────────────────────────────────────
  -- Only when markdown.nvim is reachable: `links_in_line` delegates to it,
  -- because its scanner also understands `<img src="…">` — the pattern that
  -- gives a caption in Markdown (`<figure>`/`<figcaption>`). Without
  -- markdown.nvim the built-in Markdown pattern stands and there is nothing to
  -- check here.
  if pcall(require, "markdown.core.link_scan") then
    local html = resolve.links_in_line('<img src="assets/start.png" alt="Start Screen">', 1)
    H.eq(#html, 1, "an HTML image is recognised via markdown.nvim")
    H.eq(html[1].target, "assets/start.png", "src is reported as the target")
    H.ok(html[1].from >= 1 and html[1].to >= html[1].from, "the range is 1-based and valid")

    local fig = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(fig, 0, -1, false, {
      "<figure>",
      '  <img src="https://example.com/photo.jpg" alt="Photo">',
      "  <figcaption>Figure 1: Photo</figcaption>",
      "</figure>",
    })
    vim.api.nvim_set_current_buf(fig)
    -- Cursor on the caption line: no target on the line itself, the image comes
    -- from the enclosing `<figure>` block.
    vim.api.nvim_win_set_cursor(0, { 3, 4 })
    local cap = resolve.under_cursor()
    H.ok(cap ~= nil, "the caption line resolves the block's image")
    H.eq(cap and cap.path, "https://example.com/photo.jpg", "…and the same one as the `<img>`")
    pcall(vim.api.nvim_buf_delete, fig, { force = true })
  end

  -- ── plain-path fallback via gopath.nvim (soft dependency) ────────────────
  -- Only when gopath.nvim is reachable (a soft dependency): a bare path with
  -- no link syntax at all, the case `<figure>`/Markdown links never covered.
  -- TESTS/minimal_init.lua finds it without putting it on the runtimepath; it is
  -- appended here only, in the editor of this file (`isolated = "file"`).
  if vim.g.images_gopath_dir then vim.opt.rtp:append(vim.g.images_gopath_dir) end
  local has_gopath = pcall(require, "gopath.resolve")
  if not has_gopath then
    print("n/a  gopath.nvim not found ($GOPATH_NVIM_DIR, .deps/, a sibling): the plain-path fallback is not checked")
  end
  if has_gopath then
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local target_file = dir .. "/wezterm_padding.png"
    local f = io.open(target_file, "w")
    assert(f, "could not create the fixture file")
    f:write("not a real png, existence is all that matters here")
    f:close()

    local plain_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(plain_buf, dir .. "/notes.txt")
    vim.api.nvim_buf_set_lines(plain_buf, 0, -1, false, { "see wezterm_padding.png for the measurement" })
    vim.api.nvim_set_current_buf(plain_buf)
    vim.api.nvim_win_set_cursor(0, { 1, 6 }) -- inside "wezterm_padding.png"

    local plain, plain_err = resolve.under_cursor()
    H.ok(plain ~= nil, "a bare path with no link syntax resolves via gopath.nvim: " .. tostring(plain_err))
    -- Compared by real path: macOS resolves /tmp to /private/tmp on the way.
    local function real(path)
      return resolve.normalize_path(vim.uv.fs_realpath(path) or path)
    end
    H.eq(plain and real(plain.path), real(target_file), "…to the same file")

    -- `display.gopath_fallback = false` skips gopath's resolver entirely.
    -- Proven by spying on it rather than by re-resolving: <cfile> alone
    -- already finds this particular same-directory bare filename too (the
    -- case that would NOT survive without gopath.nvim is exactly the harder
    -- one gopath exists for, not this fixture) -- the flag is about whether
    -- gopath gets consulted at all, not about this fixture's end result.
    local gopath_resolve = require("gopath.resolve")
    local original_resolve_at_cursor = gopath_resolve.resolve_at_cursor
    local called = false
    -- Spying on gopath's own function for this one assertion, not a
    -- redefinition -- restored below.
    ---@diagnostic disable-next-line: duplicate-set-field
    gopath_resolve.resolve_at_cursor = function(...)
      called = true
      return original_resolve_at_cursor(...)
    end

    require("images.config").setup({ display = { gopath_fallback = false } })
    resolve.under_cursor()
    H.falsy(called, "gopath_fallback = false skips gopath's resolver entirely")

    gopath_resolve.resolve_at_cursor = original_resolve_at_cursor
    require("images.config").setup(nil) -- restore defaults for the rest of the suite

    pcall(vim.api.nvim_buf_delete, plain_buf, { force = true })
    pcall(os.remove, target_file)
    pcall(vim.fn.delete, dir, "d")
  end

  -- A link target is text out of a Markdown buffer, so it must never be handed
  -- to vim.fn.expand: a backtick span there is a *command substitution* run
  -- through &shell. This used to execute -- confirmed, the directory appeared --
  -- and is_image was no obstacle, because its second alternative matches an
  -- extension anywhere before a `?`/`#`, so the payload could keep one inside
  -- the backticks while the whole string still read as one span to Vim.
  do
    local shell = { vim.o.shell, vim.o.shellcmdflag, vim.o.shellquote, vim.o.shellxquote, vim.o.shellredir }
    vim.o.shell = "sh"
    vim.o.shellcmdflag = "-c"
    vim.o.shellquote = ""
    vim.o.shellxquote = ""
    vim.o.shellredir = ">%s 2>&1"

    local dir = (vim.fn.tempname() .. "-resolve-shell-probe"):gsub("\\", "/")
    local probe = "`mkdir -p " .. dir .. "; echo a.png#`"

    H.ok(resolve.is_image(probe), "the payload does get past is_image (the gate is not the fix)")
    pcall(resolve.to_path, probe)
    vim.wait(1500)
    H.ok(vim.fn.isdirectory(dir) ~= 1, "to_path does not run a backtick span in the target")

    vim.o.shell, vim.o.shellcmdflag, vim.o.shellquote, vim.o.shellxquote, vim.o.shellredir =
      shell[1], shell[2], shell[3], shell[4], shell[5]
  end
end
