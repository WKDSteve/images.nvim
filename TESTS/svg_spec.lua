-- TESTS/svg_spec.lua — an SVG is converted by itself only when it refers to nothing but itself.
--
-- The first part reads texts. The second one records what is started and what is asked, and starts nothing. The third
-- one asks the real ImageMagick. References lead to files in a temporary folder only.

---@param H table harness from TESTS/harness.lua
return function(H)
  local svg, source, proc = require("images.svg"), require("images.source"), require("images.proc")
  local convert, info, blocks = require("images.convert"), require("images.info"), require("images.blocks")
  require("images.config").setup(nil)
  local OUTSIDE, UNCLEAR = svg.OUTSIDE, svg.UNCLEAR

  local NS =
    "xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink' xmlns:q='http://www.w3.org/1999/xlink'"
  local function doc(inside)
    return ("<svg %s width='40' height='30'>%s</svg>"):format(NS, inside)
  end
  local PIXEL = vim.base64.encode(require("images.testcard").build(4, 3))
  local DRAWING =
    vim.base64.encode(doc("<rect width='9' height='9'/><!-- as long as the head of a picture that is looked at -->"))
  local function utf16(text)
    return "\255\254" .. text:gsub(".", "%0\0")
  end

  -- ── texts ─────────────────────────────────────────────────────────────────
  local cases = {
    -- stands on its own
    { "plain", doc("<rect width='9' height='9' fill='red'/>") },
    {
      "a declaration and a comment",
      "\239\187\191<?xml version='1.0' encoding='UTF-8'?>\n<!-- by hand, href='a.png' -->\n" .. doc("") .. "\n",
    },
    { "latin letters", "<?xml version='1.0' encoding='ISO-8859-1'?>" .. doc("<text>\252</text>") },
    { "a part of its own", doc("<g id='a'/><use xlink:href='#a'/><use href='#a'/>") },
    { "colours of its own", doc("<rect fill='url(#g)' style='stroke:url( \"#g\" );filter:url(#f)'/>") },
    { "a style of its own", doc("<style>.a{fill:url(#g)} <![CDATA[ .b > .c{fill:red} ]]></style><rect class='a'/>") },
    { "a picture inside", doc("<image href='data:image/png;base64," .. PIXEL .. "'/>") },
    {
      "a picture inside, in lines",
      doc("<image xlink:href='data:image/png;base64,&#10;" .. PIXEL:sub(1, 20) .. "&#10;\n" .. PIXEL:sub(21) .. "'/>"),
    },
    {
      "names and numbers in a label",
      doc("<text aria-label='caf&#233; &amp; co' style='font-family:&quot;A B&quot;'>1 &lt; 2 &#65; url(x)</text>"),
    },
    {
      "a note of the editor",
      doc("<g inkscape:file='C:\\a\\b.txt' xmlns:inkscape='http://www.inkscape.org/namespaces/inkscape'/>"),
    },
    { "a processing instruction of another kind", doc("<metadata><?xpacket begin='' id='W5M0'?><?xpacket end='w'?></metadata>") },
    { "a longer end of a tag", doc("<rect width='9' height='9'\n  transform='rotate(4)' /><g></g >") },

    -- refers to something outside
    { "a file beside it", doc("<image href='a.png'/>"), OUTSIDE },
    { "the old name", doc("<image xlink:href='a.png'/>"), OUTSIDE },
    { "another prefix", doc("<image q:href='a.png'/>"), OUTSIDE },
    { "big letters", doc("<image XLINK:HREF='a.png'/>"), OUTSIDE },
    { "a file above it", doc("<image href='../a.png'/>"), OUTSIDE },
    { "a part of another file", doc("<use href='a.svg#b'/>"), OUTSIDE },
    { "a filter picture", doc("<filter><feImage href='a.png'/></filter>"), OUTSIDE },
    { "a gradient", doc("<linearGradient xlink:href='a.svg#g'/>"), OUTSIDE },
    { "an element of another kind", doc("<x:thing xmlns:x='urn:x' href='a.png'/>"), OUTSIDE },
    { "a link", doc("<a href='page.html'/>"), OUTSIDE },
    { "an empty reference", doc("<image href=''/>"), OUTSIDE },
    { "a drawing inside", doc("<image href='data:image/svg+xml;base64," .. DRAWING .. "'/>"), OUTSIDE },
    { "a style attribute", doc("<rect style='fill:url(a.svg#g)'/>"), OUTSIDE },
    { "a style attribute in quotes", doc("<rect style='fill:URL( &quot;a.svg#g&quot; )'/>"), OUTSIDE },
    { "a presentation attribute", doc("<rect fill='url(a.svg#g)'/>"), OUTSIDE },
    { "the second of two", doc("<rect style='fill:url(#g);mask:url(a.svg#m)'/>"), OUTSIDE },
    { "a style sheet that imports", doc("<style>@import 'a.css';</style>"), OUTSIDE },
    { "a style with an address", doc("<style>.a{fill:url(a.svg#g)}</style>"), OUTSIDE },
    { "a style in CDATA", doc("<style><![CDATA[.a{fill:url(a.svg#g)}]]></style>"), OUTSIDE },
    { "a style in two pieces", doc("<style>.a{fill:ur<!-- -->l(a.svg#g)}</style>"), OUTSIDE },
    { "a font", doc("<style>@font-face{src:url(data:font/woff2;base64,AAAA)}</style>"), OUTSIDE },
    { "a prefixed style", "<s:svg xmlns:s='http://www.w3.org/2000/svg'><s:style>@import 'a.css';</s:style></s:svg>", OUTSIDE },
    { "another place to start from", doc("<g xml:base='sub/'><use href='#a'/></g>"), OUTSIDE },
    { "an animated reference", doc("<image><set attributeName='href' to='a.png'/></image>"), OUTSIDE },
    { "a picture by path", doc("<image path='sub/a.png'/>"), OUTSIDE },
    { "a style sheet of the document", "<?xml-stylesheet href='a.css'?>" .. doc(""), OUTSIDE },
    { "a DOCTYPE", "<!DOCTYPE svg SYSTEM 'a.dtd'>" .. doc(""), OUTSIDE },
    { "a name of its own", "<!DOCTYPE svg [<!ENTITY e 'x'>]>" .. doc(""), OUTSIDE },
    {
      "a reference behind a comment in CDATA",
      doc("<desc><![CDATA[ <!-- ]]></desc><image href='a.png'/><desc>--&gt;</desc>"),
      OUTSIDE,
    },
    { "a sign that ends a tag, in quotes", doc("<g id='>'/><image id='>' href='a.png'/>"), OUTSIDE },

    -- cannot be said
    { "compressed", "\31\139\8\0\0\0", UNCLEAR },
    { "UTF-16", utf16(doc("<image href='a.png'/>")), UNCLEAR },
    { "another encoding", "<?xml version='1.0' encoding='UTF-7'?>" .. doc(""), UNCLEAR },
    { "a letter by its number, in a style", doc("<rect style='fill:u&#114;l(a.svg#g)'/>"), UNCLEAR },
    { "a letter by its number, in a colour", doc("<rect fill='&#x75;rl(a.svg#g)'/>"), UNCLEAR },
    { "a letter by its number, in a style sheet", doc("<style>.a{fill:u&#x72;l(a.svg#g)}</style>"), UNCLEAR },
    { "a letter by its number, in a part of its own", doc("<use href='#&#97;'/>"), UNCLEAR },
    { "an escape of CSS", doc("<rect style='fill:\\75rl(a.svg#g)'/>"), UNCLEAR },
    { "an escape of CSS in a style sheet", doc("<style>\\40import 'a.css';</style>"), UNCLEAR },
    { "a drawing that says it is a picture", doc("<image href='data:image/png;base64," .. DRAWING .. "'/>"), UNCLEAR },
    { "a name nobody gave", doc("<text>&nbsp;</text>"), UNCLEAR },
    { "no end", "<svg><image", UNCLEAR },
    { "a value without quotes", "<svg><g id=a></g></svg>", UNCLEAR },
    { "another document", "<html><img src='a.png'/></html>", UNCLEAR },
    { "nothing", "", UNCLEAR },
    { "text", "a.png", UNCLEAR },
  }
  local wrong = {}
  for _, case in ipairs(cases) do
    local got = svg.check(case[2])
    if got ~= case[3] then wrong[#wrong + 1] = ("%s: %s"):format(case[1], tostring(got)) end
  end
  H.eq(vim.inspect(wrong), "{}", "what refers to something outside itself")

  -- ── what is started, and what is asked ────────────────────────────────────
  local CLEAN, HELD = doc("<rect width='9' height='9' fill='red'/>"), doc("<image href='a.png' width='9' height='9'/>")
  local dialog = require("lib.nvim.ui.dialog")
  local terminal, images = require("images.terminal"), require("images")
  local real = {
    sync = proc.sync,
    async = proc.async,
    bin = proc.magick_bin,
    yesno = dialog.yesno,
    uis = vim.api.nvim_list_uis,
    capability = terminal.capability,
    notify = vim.notify,
    draw = terminal.draw,
  }
  local started, asked, said, answer = {}, {}, {}, nil
  local function stand_in()
    proc.magick_bin = function()
      return "magick"
    end
    local function run(argv)
      started[#started + 1] = table.concat(argv, " ")
      local out = argv[#argv]
      if argv[2] == "identify" then return { code = 0, signal = 0, stdout = "SVG 40 30", stderr = "" } end
      if out == "RGB:-" then return { code = 0, signal = 0, stdout = ("\1"):rep(100000), stderr = "" } end
      H.write(out, require("images.testcard").build(40, 30))
      return { code = 0, signal = 0, stdout = "", stderr = "" }
    end
    proc.sync = function(argv)
      return run(argv), false
    end
    proc.async = function(argv, _, on_exit)
      on_exit(run(argv))
    end
    dialog.yesno = function(question, _, cb)
      asked[#asked + 1] = question
      if answer ~= nil then cb(answer) end
    end
    vim.api.nvim_list_uis = function()
      return { {} }
    end
    terminal.capability = function()
      return { ok = true }
    end
    -- the draw reads the file as the real one does
    terminal.draw = function(file)
      local raw, err = terminal.read_file(file)
      return raw ~= nil, err
    end
    vim.notify = function(msg, level)
      said[#said + 1] = ("%s %s"):format(
        level == vim.log.levels.INFO and "info" or level == vim.log.levels.WARN and "warn" or "error",
        msg
      )
    end
  end
  local function restore()
    proc.sync, proc.async, proc.magick_bin = real.sync, real.async, real.bin
    dialog.yesno, vim.api.nvim_list_uis = real.yesno, real.uis
    terminal.capability, terminal.draw, vim.notify = real.capability, real.draw, real.notify
    images.clear()
  end
  local function reset(yes)
    started, asked, said, answer = {}, {}, {}, yes
  end
  local function told(text)
    vim.wait(500, function()
      return #said > 0
    end, 5)
    return vim.iter(said):any(function(line)
      return line:find("^info ") ~= nil and line:find(text, 1, true) ~= nil
    end)
  end

  local passed, failure = pcall(H.tmpdir, function(dir)
    stand_in()
    local made = 0
    ---@param text string
    ---@return string path a new file, so nothing is remembered about it
    local function file(text, ext)
      made = made + 1
      local path = ("%s/%d.%s"):format(dir, made, ext or "svg")
      H.write(path, text)
      return path
    end

    -- by itself: no process for a drawing that is held, one for any other
    local places = {
      identify = function(path)
        return info.collect(path)
      end,
      blocks = function(path)
        return blocks.sample({ path }, 4, 2)
      end,
      conversion = function(path)
        return convert.to_png(path)
      end,
      draw = function(path)
        return images.draw(0, "full", path)
      end,
    }
    for name, place in vim.spairs(places) do
      reset()
      place(file(CLEAN))
      H.eq(#started, 1, name .. ": a drawing that stands on its own is converted")
      H.contains(started[1], " svg:", name .. ": ... as an SVG")
      reset()
      place(file(HELD))
      H.eq(#started, 0, name .. ": one that refers to a file is not")
      H.eq(#asked, 0, name .. ": ... and nobody is asked")
      reset()
      place(file("\31\139\8\0", "svgz"))
      H.eq(#started, 0, name .. ": a compressed one is not")
    end
    reset()
    images.draw(0, "full", file(HELD))
    H.ok(told("refers to something outside itself"), "a draw by itself leaves a note, no error")
    H.ok(
      vim.iter(require("images.info").lines(assert(info.collect(file(HELD))))):any(function(line)
        return line:find("outside itself", 1, true) ~= nil
      end),
      ":Image info says why there is no size"
    )
    H.write(dir .. "/large.svg", "<svg>" .. (" "):rep(svg.MAX_BYTES) .. "</svg>")
    H.eq(svg.held(dir .. "/large.svg"), UNCLEAR, "a very large file is not read")

    -- a command for the picture under the cursor asks
    local function cursor_on(path)
      H.scratch({ ("![a](%s)"):format(path) }, "markdown")
      vim.api.nvim_win_set_cursor(0, { 1, 2 })
    end
    local function draw()
      return images.draw(nil, "center")
    end
    for name, command in vim.spairs({ show = images.hover, zen = images.zen, draw = draw }) do
      local path = file(HELD)
      cursor_on(path)
      reset(false)
      command()
      H.eq(#asked, 1, name .. " under the cursor: asks")
      H.contains(asked[1], path, name .. ": ... and names the file")
      H.eq(#started, 0, name .. ": No starts nothing")
      reset(true)
      command()
      H.eq(#asked, 1, name .. ": asks again after a No")
      vim.wait(500, function()
        return #started > 0
      end, 5)
      H.ok(#started >= 1, name .. ": Yes converts it")
      images.clear()
      reset()
      cursor_on(path)
      command()
      H.eq(#asked, 0, name .. ": the yes holds for this version of the file")
      images.clear()
      H.write(path, HELD .. "\n")
      reset(false)
      command()
      H.eq(#asked, 1, name .. ": another version is asked about again")
    end

    -- block graphics: no window that would only close again
    do
      local path = file(HELD)
      reset()
      local ok, why = require("images.ascii").open(path, require("images.config").get().display)
      H.eq(tostring(ok) .. tostring(why), "false" .. OUTSIDE, "block graphics: refused with the reason")
      H.eq(require("images.ascii").is_open(), false, "... before a window opens")
    end

    -- the file changes while the question is open
    do
      local path = file(HELD)
      reset()
      local late
      dialog.yesno = function(_, _, cb)
        late = cb
      end
      images.show(path)
      H.write(path, HELD .. "<!-- another -->")
      late(true)
      H.eq(#started, 0, "a yes is for the file that was asked about")
      H.ok(
        vim.iter(said):any(function(line)
          return line:find("^warn ") ~= nil and line:find("changed meanwhile", 1, true) ~= nil
        end),
        "... and that is said"
      )
      stand_in()
    end

    -- the name was typed
    require("images.bindings.usrcmds").register(require("images.config").get())
    for _, command in ipairs({ "show", "zen", "draw center" }) do
      local path = file(HELD)
      reset(false)
      vim.cmd(("Image %s %s"):format(command, path))
      vim.wait(500, function()
        return #started > 0
      end, 5)
      H.eq(#asked, 0, command .. " with a name: no question")
      H.ok(#started >= 1, command .. " with a name: converted")
      images.clear()
    end

    -- converted before: the PNG in the cache is shown, nothing is started
    do
      local path = file(HELD)
      H.write(
        vim.fn.fnamemodify(assert(convert.to_png(file(CLEAN))), ":h")
          .. "/"
          .. vim.fs.basename(
            vim.fn.sha256(path .. ":" .. require("images.cache").version(assert(vim.uv.fs_stat(path)))) .. ".png"
          ),
        require("images.testcard").build(40, 30)
      )
      reset(false)
      H.ok(terminal.read_file(path) ~= nil, "a converted one is shown from the cache")
      H.eq(assert(info.collect(path)).width, 40, "... and has a size")
      images.show(path)
      H.eq(#started + #asked, 0, "... without a process and without a question")
    end

    -- nobody there to ask
    vim.api.nvim_list_uis = function()
      return {}
    end
    reset(true)
    H.eq(images.show(file(HELD)), false, "without an interface it is not shown")
    H.eq(#started + #asked, 0, "... and nothing is started")
  end)
  restore()
  if not passed then error(failure, 0) end

  -- ── the real ImageMagick ──────────────────────────────────────────────────
  if not proc.has_magick() then
    print("n/a  whether a drawing is still converted needs ImageMagick (magick)")
    return
  end
  H.tmpdir(function(dir)
    H.write(dir .. "/red.png", require("images.testcard").build(9, 9))
    H.write(dir .. "/clean.svg", CLEAN)
    H.write(dir .. "/held.svg", doc(("<image xlink:href='%s/red.png' width='9' height='9'/>"):format(dir)))
    H.write(dir .. "/inside.svg", doc("<image xlink:href='data:image/png;base64," .. PIXEL .. "' width='9' height='9'/>"))
    for _, name in ipairs({ "clean", "inside" }) do
      local png, err = convert.to_png(("%s/%s.svg"):format(dir, name))
      H.ok(png ~= nil, name .. ".svg is converted by itself: " .. tostring(err))
      H.eq(assert(require("images.pixels").read(png)).width, 40, name .. ".svg: its size")
    end
    local png, err = convert.to_png(dir .. "/held.svg")
    H.eq(png, nil, "held.svg is not")
    H.eq(err, OUTSIDE, "... and says why")
    svg.admit(dir .. "/held.svg", true, function()
      png, err = convert.to_png(dir .. "/held.svg")
    end)
    H.ok(png ~= nil, "held.svg is converted once the user gave its name: " .. tostring(err))
  end)
end
