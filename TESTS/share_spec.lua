-- TESTS/share_spec.lua — links of a document to a picture on another computer. Windows only, and played on every system:
-- whatever would look at a disk or start something is replaced, writes down what it was asked and answers from the case
-- (exactly one file exists). No network, no dialog, no program.

---@param H table harness from TESTS/harness.lua
return function(H)
  local ok = H.ok
  local function eq(got, want, msg)
    H.eq(vim.inspect(got), vim.inspect(want), msg)
  end
  local uv = vim.uv
  local HOST, DIALOG, MARKDOWN = "lib.nvim.fs.foreign_host", "lib.nvim.ui.dialog", "markdown.util.path"

  local case = {}
  local function key(p)
    return (tostring(p):gsub("\\", "/"):gsub("/%./", "/"):lower())
  end
  local function there(p)
    return case.exists ~= nil and key(p) == key(case.exists)
  end
  local function looked(p)
    case.log[#case.log + 1] = key(p)
  end

  -- ── replacements ──────────────────────────────────────────────────────────
  local undo = {}
  local function put(tbl, name, value)
    local old = rawget(tbl, name)
    undo[#undo + 1] = function()
      rawset(tbl, name, old)
    end
    rawset(tbl, name, value)
  end

  local STAT = { type = "file", size = 1, ino = 1, dev = 1, mode = 33188, mtime = { sec = 0, nsec = 0 } }
  local function replace()
    put(uv, "cwd", function()
      return case.cwd
    end)
    for _, name in ipairs({ "fs_stat", "fs_lstat", "fs_access" }) do
      put(uv, name, function(p)
        looked(p)
        return there(p) and STAT or nil
      end)
    end
    put(uv, "fs_realpath", function(p)
      looked(p)
      return there(p) and p or nil
    end)
    for _, name in ipairs({ "fs_open", "fs_scandir" }) do
      put(uv, name, function(p)
        looked(p)
        return nil, "ENOENT"
      end)
    end
    put(vim.fn, "fnamemodify", function(p, mods)
      if mods:find(":p", 1, true) then looked(p) end
      return mods:find(":h", 1, true) and p:match("^(.*)[/\\]") or p
    end)
    put(vim.fn, "getcwd", function()
      return case.cwd
    end)
    put(vim.fn, "expand", function(p)
      return p == "<cfile>" and case.cfile or p
    end)
    put(vim.api, "nvim_buf_get_name", function()
      return case.dir .. "/index.md"
    end)
    put(vim.api, "nvim_list_uis", function()
      return case.uis or { {} }
    end)
    put(vim, "system", function(argv)
      looked(table.concat(argv, " "))
      error("no program is started here")
    end)
    put(vim, "notify", function(msg)
      case.said[#case.said + 1] = msg
    end)
    local normalize = vim.fs.normalize
    put(vim.fs, "normalize", function(p, opts)
      return normalize(p, vim.tbl_extend("force", opts or {}, { win = true }))
    end)
    put(package.loaded, DIALOG, {
      yesno = function(question, _, cb, opts)
        case.asked[#case.asked + 1] = { question = question, before = #case.log, opts = opts }
        if case.answer ~= nil then cb(case.answer) end
      end,
    })
    put(package.loaded, "ui.kit", nil)
    put(package.preload, "ui.kit", function()
      error("module 'ui.kit' not found")
    end)
    put(require("images.share"), "is_windows", function()
      return true
    end)
    -- the end of the road: what would be drawn
    put(package.loaded, "images.ascii", {
      wanted = function()
        return true
      end,
      open = function(file)
        case.shown = key(file)
        return true
      end,
      is_open = function()
        return false
      end,
      close = function() end,
      only_one_changed = function()
        return false
      end,
    })
  end

  ---@param dir string folder of the document
  ---@param exists string|nil the one file that is there
  ---@param more table|nil
  local function start(dir, exists, more)
    case = vim.tbl_extend("force", {
      dir = dir,
      cwd = (dir:gsub("[/\\]docs$", "")),
      exists = exists,
      log = {},
      asked = {},
      said = {},
    }, more or {})
  end

  ---What was looked at on a computer other than the one of the document.
  ---@param to integer|nil
  local function strangers(to)
    local out = {}
    for i = 1, to or #case.log do
      local host = case.log[i]:match("^//([^/]+)")
      if host and host ~= key(case.dir):match("^//([^/]+)") then out[#out + 1] = case.log[i] end
    end
    return out
  end

  ---@param ... string
  local function lines(...)
    vim.bo.modifiable = true
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { ... })
    vim.api.nvim_win_set_cursor(0, { 1, 5 })
  end

  local FAR = "//andere/share/x.png"
  local DOCS = { "//nas/share/docs", "C:/proj/docs", [[\\nas\share\docs]], "//wsl.localhost/Distro/docs" }

  ---What a link means there; `false`: nothing, it is on another computer.
  local function targets(dir)
    local base = key(dir)
    local own = base:match("^(//[^/]+/[^/]+)") or "c:"
    return {
      { "x.png", base .. "/x.png" },
      { "./img/x.png", base .. "/img/x.png" },
      { "my%20x.png", base .. "/my x.png" },
      { "$TIMAGES_SUB/x.png", base .. "/sub/x.png" },
      { own .. "/pics/x.png", own .. "/pics/x.png" },
      { FAR, FAR, far = true },
      { [[\\andere\share\x.png]], FAR, far = true },
      { [[/\andere\share\x.png]], FAR, far = true },
      { "%2F%2Fandere/share/x.png", FAR, far = true },
      { "//andere/share/my%20x.png", "//andere/share/my x.png", far = true },
      { "$TIMAGES_NAS/x.png", FAR, far = true },
      { "//andere/share/$TIMAGES_SUB/x.png", "//andere/share/sub/x.png", far = true },
      { "//andere/share/$TIMAGES_SUB/x.png", "//andere/share/$timages_sub/x.png", far = true },
    }
  end

  ---@param title string
  local function cases(title)
    local images, resolve = require("images"), require("images.resolve")
    for _, dir in ipairs(DOCS) do
      for _, t in ipairs(targets(dir)) do
        local name = ("%s: %s in %s"):format(title, t[1], dir)
        start(dir, t[2])
        local path, away = resolve.to_path(t[1])
        eq(strangers(), {}, name .. ": no other computer is looked at")
        eq(path and key(path), not t.far and t[2] or nil, name .. ": to_path")
        eq(away ~= nil, t.far == true, name .. ": and it says so")

        start(dir, t[2], { answer = true })
        lines("![x](" .. t[1] .. ")")
        ok(images.hover(), name .. ": hover")
        eq(case.shown, t[2], name .. ": the picture")
        eq(#case.asked, t.far and 1 or 0, name .. ": questions")
        if t.far then eq(strangers(case.asked[1].before), {}, name .. ": nothing looked before the answer") end
      end
    end
  end

  local function body()
    vim.env.TIMAGES_SUB, vim.env.TIMAGES_NAS = "sub", "//andere/share"
    require("images.config").setup({ display = { assume_supported = true, terminal_probe = false } })
    local images, resolve, scan = require("images"), require("images.resolve"), require("images.scan")
    local share = require("images.share")
    replace()

    -- ── resolving ───────────────────────────────────────────────────────────
    local function without(mod)
      put(package.loaded, mod, nil)
      put(package.preload, mod, function()
        error("module '" .. mod .. "' not found")
      end)
    end
    without(MARKDOWN)
    cases("alone")

    -- a markdown.nvim that looks at what it is given, and one that takes the answer
    local got
    put(package.loaded, MARKDOWN, {
      resolve = function(target, yes)
        got = { target, yes }
        local path = require("lib.nvim.cross.fs.expand_path")(target)
        uv.fs_stat(path)
        return (path:gsub("/", "\\"))
      end,
    })
    cases("with markdown.nvim")
    start("C:/proj/docs", FAR)
    eq(key(resolve.to_path(FAR, nil, nil, "andere")), FAR, "after a yes")
    eq(got, { FAR, "andere" }, "markdown.nvim gets the answer")
    package.loaded[MARKDOWN].resolve = function()
      return FAR
    end
    start("C:/proj/docs", FAR)
    eq({ resolve.to_path("x.png"), strangers() }, { nil, {} }, "where markdown.nvim leads is checked as well")
    package.loaded[MARKDOWN] = nil

    -- an older lib.nvim
    without(HOST)
    package.loaded["images.share"] = nil
    put(require("images.share"), "is_windows", function()
      return true
    end)
    cases("an older lib.nvim")
    local coarse = require("images.share")
    eq(coarse.host([[\\?\UNC\nas\share\x]]), "", "coarse: unclear")
    eq(coarse.host([[\??\UNC\nas\share\x]]), "", "coarse: the third spelling")
    eq(coarse.host([[\\?\C:\x]]), nil, "coarse: a drive")
    eq(coarse.host("//nas/share/../../x"), "", "coarse: `..`")
    package.loaded["images.share"] = share

    -- ── one picture: every command asks ─────────────────────────────────────
    local COMMANDS = {
      hover = images.hover,
      info = images.info,
      export = images.export,
      scale = function()
        return images.scale("50%")
      end,
      optimise = images.optimise,
      convert = function()
        return images.convert("jpg")
      end,
      ocr = images.ocr,
      draw = function()
        return (images.draw(0, "full"))
      end,
      redact = images.redact,
      zen = images.zen,
      ["zen with on_select"] = function()
        return images.zen(nil, { on_select = function() end })
      end,
      replace = function()
        images.replace()
        return true
      end,
    }
    local typed_path = resolve.typed_path
    for name, run in pairs(COMMANDS) do
      local handed
      resolve.typed_path = function(path) -- where a path given to a command goes; the command ends there
        handed = key(path)
        return nil
      end
      -- a closed dialog answers no; one that stays open calls nothing
      for _, a in ipairs({ { "yes", true, FAR }, { "no", false }, { "no answer", nil } }) do
        handed = nil
        start("C:/proj/docs", FAR, { answer = a[2] })
        lines("![x](//andere/share/x.png)")
        ok(run(), name .. ": taken")
        eq(#case.asked, 1, name .. ": asked once")
        ok(case.asked[1].question:find("computer: andere", 1, true), name .. ": names the computer")
        eq(case.asked[1].opts.unprompted, true, name .. ": keys typed before do not count")
        eq(strangers(case.asked[1].before), {}, name .. ": nothing looked before")
        eq(handed, a[3], name .. ": " .. a[1])
        if a[2] ~= true then eq(strangers(), {}, name .. ": nor after " .. a[1]) end
      end
      handed = nil
      start("C:/proj/docs", FAR, { uis = {}, answer = true })
      run()
      eq({ #case.asked, handed, strangers() }, { 0, nil, {} }, name .. ": without a user interface")
      ok(case.said[1]:find("nobody can be asked", 1, true), name .. ": and it says so")
    end
    resolve.typed_path = typed_path

    -- the dialog itself: "No" is offered first, and <Esc> is a no
    local fake = package.loaded[DIALOG]
    package.loaded[DIALOG] = nil
    without("lib.nvim.ui.kit")
    for _, a in ipairs({ { "yes", 2, FAR }, { "no", 1 }, { "<Esc>", nil } }) do
      start("C:/proj/docs", FAR)
      lines("![x](//andere/share/x.png)")
      local answered
      put(vim.ui, "select", function(items, opts, cb)
        ok(items[1] == "No" and items[2]:find("^Yes"), "dialog: No comes first")
        ok(opts.prompt:find("andere", 1, true), "dialog: names the computer")
        cb(items[a[2]], a[2])
        vim.schedule(function()
          answered = true
        end)
      end)
      ok(images.hover(), "dialog: taken")
      vim.wait(1000, function()
        return answered
      end, 5)
      eq(case.shown, a[3], "dialog: " .. a[1])
    end
    package.loaded[DIALOG] = fake

    -- a path that is given is the user's, or was asked about where it came from
    start("C:/proj/docs", FAR)
    ok(images.show(FAR), "a given path")
    eq({ #case.asked, case.shown }, { 0, FAR }, "a given path is not asked about")

    -- a name in the text, without a link: gopath.nvim would look at it
    local went = 0
    put(package.loaded, "gopath.resolve", {
      resolve_at_cursor = function()
        went = went + 1
        return case.gopath
      end,
    })
    for _, line in ipairs({ "see //andere/share/x.png", [[see "\\andere\share\x.png"]], "see $TIMAGES_NAS/x.png there" }) do
      start("C:/proj/docs", FAR, { cfile = "//andere/share/x.png", answer = false })
      lines(line)
      ok(images.hover(), line)
      eq({ went, #case.asked, strangers() }, { 0, 1, {} }, line)
    end
    start("//nas/share/docs", "//nas/share/x.png", { gopath = { exists = true, path = "//nas/share/x.png" } })
    lines("see //nas/share/x.png")
    ok(images.hover(), "a name on the own share")
    eq({ went, #case.asked, case.shown }, { 1, 0, "//nas/share/x.png" }, "a name on the own share")

    -- ── whose computer ──────────────────────────────────────────────────────
    start([[\\?\GLOBALROOT\docs]])
    eq(share.foreign([[\\.\pipe\x]]), "", "an unclear one is nobody's own")
    eq(share.foreign([[\\.\pipe\x]], 0, "//./pipe/x"), nil, "a yes counts for that path")
    eq(share.foreign([[\\.\pipe\y]], 0, "//./pipe/x"), "", "and for no other")
    start("C:/docs", nil, { cwd = [[\\NAS\share]] })
    eq(share.foreign("//nas/share/x"), nil, "the computer of the working directory")
    start("//nas/share/docs", nil, { cwd = "C:/docs" })
    eq(share.foreign([[\\NAS\other\x]]), nil, "the computer of the document")
    eq(share.host("/??/UNC/nas/share/x"), "nas", "the third spelling, with slashes")
    ok(require("images.orphan_index").is_network("/??/UNC/nas/share/x"), "the search for unused images has the same rule")

    -- ── lists: nothing is looked up, one quiet line ─────────────────────────
    local dir = "//nas/share/docs"
    local function document()
      start(dir, dir .. "/here.png")
      lines("![](here.png)", "![](//andere/share/a.png) ![](%2F%2Fandere/share/b.png)", "![]($TIMAGES_NAS/c.png) ![](gone.png)")
    end
    local function quiet(what)
      eq(strangers(), {}, what .. ": no look")
      eq(#case.asked, 0, what .. ": no question")
      ok(
        (case.said[1] or ""):find("3 image(s) on another computer left out", 1, true),
        what .. ": says it: " .. tostring(case.said[1])
      )
    end
    for _, opts in ipairs({ { remote = true }, { here = true }, {} }) do
      document()
      local found, missing, away = scan.buffer(0, nil, nil, opts)
      eq({ #found, #away, strangers() }, { 1, 3, {} }, "scan " .. vim.inspect(opts))
      eq(#missing, opts.here and 1 or 4, "scan: unresolvable " .. vim.inspect(opts))
    end
    document()
    images.list()
    quiet("list")
    ok(case.said[2]:find("1 image link(s) unresolvable, e.g. gone.png", 1, true), "list: the others are counted alone")
    eq(case.shown, dir .. "/here.png", "list: the own one is there")

    local board
    put(package.loaded, "images.board", {
      open = function(paths)
        board = paths
        return true
      end,
      close = function() end,
    })
    document()
    images.gallery()
    quiet("gallery")
    eq(#board, 1, "gallery")
    document()
    images.gallery_range(1, 3)
    quiet("gallery of a range")

    local pdf
    put(require("images.convert"), "to_pdf_multi", function(paths)
      pdf = paths
    end)
    -- the file is only played: its first bytes are those of a photo
    put(require("images.source"), "format", function(path)
      looked(path)
      return "png"
    end)
    document()
    images.export_range(1, 3)
    quiet("export of a range")
    eq(#pdf, 1, "export of a range")

    start(dir)
    lines("![](//andere/share/a.png)", "![](//andere/share/b.png)", "![](//andere/share/c.png)")
    eq(images.step(1), false, "next")
    quiet("next")
    document()
    eq({ #(scan.pictures(0)), strangers() }, { 1, {} }, "the pages of zen")

    -- ── elsewhere two slashes in front are an ordinary path ─────────────────
    share.is_windows = function()
      return false
    end
    start("/proj/docs", FAR)
    eq(key(resolve.to_path(FAR)), FAR, "elsewhere: found")
    lines("![x](//andere/share/x.png)")
    ok(images.hover(), "elsewhere: shown")
    eq({ #case.asked, case.shown }, { 0, FAR }, "elsewhere: nobody is asked")
    local found, missing, away = scan.buffer(0)
    eq({ #found, #missing, #away }, { 1, 0, 0 }, "elsewhere: scan")
    found, missing, away = scan.buffer(0, nil, nil, { remote = true })
    eq({ #found, #missing, #away }, { 0, 1, 0 }, "elsewhere: a list with addresses, as before")
    eq(#scan.buffer(0, nil, nil, { here = true }), 0, "elsewhere: here, as before")
    eq(share.is_network("/??/x"), false, "elsewhere: a folder of that name")
  end

  vim.cmd.enew({ bang = true })
  local saved = { sub = vim.env.TIMAGES_SUB, nas = vim.env.TIMAGES_NAS }
  local done, err = xpcall(body, debug.traceback)
  for i = #undo, 1, -1 do
    undo[i]()
  end
  vim.env.TIMAGES_SUB, vim.env.TIMAGES_NAS = saved.sub, saved.nas
  vim.bo.modified = false
  H.ok(done, tostring(err))
end
