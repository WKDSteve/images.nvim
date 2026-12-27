-- TESTS/svg_write_spec.lua — a command that writes a new file reads an SVG with references only after a yes.
--
-- The rule of svg_spec.lua for export, scale, optimise, convert, redact, replace and the keys of the zen window.
-- ImageMagick is a stand-in that records its argv and writes a small file; the last part asks the real one.
-- References lead to files in a temporary folder only.

---@param H table harness from TESTS/harness.lua
return function(H)
  local svg, proc, convert = require("images.svg"), require("images.proc"), require("images.convert")
  local images, dialog = require("images"), require("lib.nvim.ui.dialog")
  require("images.config").setup(nil)
  local testcard = require("images.testcard").build(40, 30)
  local NS = "xmlns='http://www.w3.org/2000/svg' width='40' height='30'"
  local CLEAN = ("<svg %s><rect width='9' height='9' fill='red'/></svg>"):format(NS)
  local HELD = ("<svg %s><image href='a.png' width='9' height='9'/></svg>"):format(NS)

  local real = {
    async = proc.async,
    sync = proc.sync,
    bin = proc.magick_bin,
    yesno = dialog.yesno,
    uis = vim.api.nvim_list_uis,
    notify = vim.notify,
    pdfport = package.loaded["pdfport"],
    copy = package.loaded["lib.nvim.cross.copy_image_to_clipboard"],
  }
  local started, asked, said, copied, on_ask = {}, {}, {}, {}, nil

  ---@param yes boolean|nil nil: the question stays open
  local function reset(yes)
    started, asked, said, copied = {}, {}, {}, {}
    on_ask = yes ~= nil and function(cb)
      cb(yes)
    end or nil
  end

  local function stand_in()
    proc.magick_bin = function()
      return "magick"
    end
    proc.async = function(argv, _, on_exit)
      started[#started + 1] = argv
      if argv[2] == "identify" then return on_exit({ code = 0, signal = 0, stdout = "SVG 40 30", stderr = "" }) end
      -- small, so that optimise keeps it
      H.write(argv[#argv], "\137PNG\r\n\26\n")
      on_exit({ code = 0, signal = 0, stdout = "", stderr = "" })
    end
    proc.sync = function(argv)
      started[#started + 1] = argv
      if argv[2] ~= "identify" then H.write(argv[#argv], testcard) end
      return { code = 0, signal = 0, stdout = "SVG 40 30", stderr = "" }, false
    end
    dialog.yesno = function(question, _, cb, opts)
      asked[#asked + 1] = question
      H.ok(opts.unprompted, "the question does not take keys that were meant for something else")
      if on_ask then on_ask(cb) end
    end
    vim.api.nvim_list_uis = function()
      return { {} }
    end
    vim.notify = function(msg, level)
      said[#said + 1] = (level == vim.log.levels.INFO and "info " or level == vim.log.levels.WARN and "warn " or "error ") .. msg
    end
    package.loaded["pdfport"] = {} -- none that can make a PDF of images
    package.loaded["lib.nvim.cross.copy_image_to_clipboard"] = function(path, cb)
      copied[#copied + 1] = path
      cb(true)
    end
  end
  local function restore()
    proc.async, proc.sync, proc.magick_bin = real.async, real.sync, real.bin
    dialog.yesno, vim.api.nvim_list_uis, vim.notify = real.yesno, real.uis, real.notify
    package.loaded["pdfport"] = real.pdfport
    package.loaded["lib.nvim.cross.copy_image_to_clipboard"] = real.copy
  end
  ---@return string|nil what the first start was given to read, with slashes
  local function input()
    return started[1] and (started[1][2]:gsub("\\", "/")) or nil
  end
  ---@param kind string
  ---@param text string
  local function told(kind, text)
    vim.wait(500, function()
      return #said > 0
    end, 5)
    return vim.iter(said):any(function(line)
      return vim.startswith(line, kind) and line:find(text, 1, true) ~= nil
    end)
  end
  local function settle()
    vim.wait(30, function()
      return false
    end, 5)
  end

  local function body(dir)
    -- one spelling of the folder, also on Windows
    dir = vim.fs.normalize(vim.uv.fs_realpath(dir) or dir, { expand_env = false })
    stand_in()
    local made = 0
    ---@param text string
    ---@param ext string|nil
    ---@return string path alone in a folder of its own
    local function file(text, ext)
      made = made + 1
      vim.fn.mkdir(("%s/%d"):format(dir, made))
      local path = ("%s/%d/p.%s"):format(dir, made, ext or "svg")
      H.write(path, text)
      return path
    end
    ---@param path string
    ---@return integer files beside it, itself included
    local function beside(path)
      return #vim.fn.readdir(vim.fs.dirname(path))
    end
    local function cursor_on(path)
      H.scratch({ ("![a](%s)"):format(path) }, "markdown")
      vim.api.nvim_win_set_cursor(0, { 1, 2 })
    end
    ---@param n integer
    local function starts(n)
      vim.wait(1000, function()
        return #started >= n
      end, 5)
      settle()
      return #started
    end

    local commands = {
      export = { lua = images.export, cmd = "export" },
      scale = {
        lua = function(path, opts)
          return images.scale("50%", path, opts)
        end,
        cmd = "scale 50%",
      },
      optimise = { lua = images.optimise, cmd = "optimise" },
      convert = {
        lua = function(path, opts)
          return images.convert("webp", path, opts)
        end,
        cmd = "convert webp",
      },
      ["convert pdf"] = {
        lua = function(path, opts)
          return images.convert("pdf", path, opts)
        end,
        cmd = "convert pdf",
      },
    }
    commands.export.lua = function(path, opts)
      return images.export(path, nil, opts)
    end
    require("images.bindings.usrcmds").register(require("images.config").get())

    local held = {
      ["an SVG with a reference"] = { HELD, "svg" },
      ["a compressed SVG"] = { "\31\139\8\0 and more", "svgz" },
      ["a drawing under the name of a photo"] = { HELD, "png" },
      ["a file of no known format"] = { "no picture", "png" },
    }
    local exts = require("images.config").get().extensions
    exts[#exts + 1] = "svgz"

    for name, command in vim.spairs(commands) do
      -- nothing in the way: no question
      for label, plain in
        vim.spairs({
          ["a photo"] = { testcard, "png", "png:" },
          ["a photo under another name"] = { testcard, "jpg", "png:" },
          ["an SVG on its own"] = { CLEAN, "svg", "" },
        })
      do
        local path = file(plain[1], plain[2])
        reset()
        command.lua(path)
        H.eq(starts(1), 1, ("%s, %s: made"):format(name, label))
        H.eq(#asked, 0, ("%s, %s: no question"):format(name, label))
        H.eq(input(), plain[3] .. path, ("%s, %s: what is read"):format(name, label))
      end

      for label, kind in vim.spairs(held) do
        local what = ("%s, %s"):format(name, label)
        -- under the cursor
        local path = file(kind[1], kind[2])
        cursor_on(path)
        reset()
        command.lua()
        settle()
        H.eq(#asked, 1, what .. ": asks")
        H.contains(asked[1] or "", path, what .. ": ... and names the file")
        H.eq(#started, 0, what .. ": nothing is started while the question is open")
        H.eq(beside(path), 1, what .. ": ... and nothing written")
        reset(false)
        command.lua()
        settle()
        H.eq(#started, 0, what .. ": No starts nothing")
        H.eq(beside(path), 1, what .. ": ... and writes nothing")
        reset(true)
        command.lua()
        H.eq(starts(1), 1, what .. ": Yes makes the file")
        H.eq(input(), path, what .. ": ... read as before")
        H.eq(beside(path), 2, what .. ": ... beside the picture")

        -- a path from a tree, a menu, another plugin
        path = file(kind[1], kind[2])
        reset(false)
        command.lua(path)
        settle()
        H.eq(#asked, 1, what .. ", handed on: asks")
        H.eq(#started, 0, what .. ", handed on: No starts nothing")

        -- typed
        path = file(kind[1], kind[2])
        reset(false)
        vim.cmd(("Image %s %s"):format(command.cmd, path))
        H.eq(starts(1), 1, what .. ", typed: made")
        H.eq(#asked, 0, what .. ", typed: no question")
      end

      -- the file changes while the question is open
      local path = file(HELD)
      reset()
      on_ask = function(cb)
        H.write(path, HELD .. "<!-- another -->")
        cb(true)
      end
      command.lua(path)
      settle()
      H.eq(#started, 0, name .. ": a yes is for the file that was asked about")
      H.eq(beside(path), 1, name .. ": ... nothing is written")
      H.ok(told("warn ", "changed meanwhile"), name .. ": ... and that is said")

      -- nobody there
      local uis = vim.api.nvim_list_uis
      vim.api.nvim_list_uis = function()
        return {}
      end
      reset(true)
      H.eq(command.lua(file(HELD)), false, name .. ": without an interface nothing is started")
      H.eq(#started + #asked, 0, name .. ": ... and nothing asked")
      vim.api.nvim_list_uis = uis
    end

    -- ── several at once ─────────────────────────────────────────────────────
    do
      local set = dir .. "/set"
      vim.fn.mkdir(set)
      H.write(set .. "/a.png", testcard)
      H.write(set .. "/b.svg", HELD)
      H.write(set .. "/c.svg", CLEAN)
      H.write(set .. "/d.svg", HELD)
      H.scratch({ ("![](%s/a.png)"):format(set), ("![](%s/b.svg)"):format(set), ("![](%s/c.svg)"):format(set) }, "markdown")
      for label, run in
        vim.spairs({
          folder = function()
            vim.cmd(("Image export %s --out=%s/out.pdf"):format(set, dir))
          end,
          glob = function()
            vim.cmd(("Image export %s/*.svg --yes --out=%s/out.pdf"):format(set, dir))
          end,
          range = function()
            vim.cmd(("1,3Image export --out=%s/out.pdf"):format(dir))
          end,
        })
      do
        reset(false)
        run()
        settle()
        H.eq(#asked, 1, label .. ": one question for all")
        H.contains(asked[1] or "", "b.svg", label .. ": ... that names the first")
        H.eq(#started, 0, label .. ": No makes no PDF")
        H.eq(vim.uv.fs_stat(dir .. "/out.pdf"), nil, label .. ": ... at all")
      end
      reset(true)
      vim.cmd(("Image export %s --out=%s/out.pdf"):format(set, dir))
      H.eq(starts(1), 1, "folder: Yes makes one PDF")
      H.eq(
        table.concat(started[1] or {}, " ", 2, 5),
        ("png:%s/a.png %s/b.svg %s/c.svg %s/d.svg"):format(set, set, set, set),
        "folder: ... of all pictures, in order"
      )
      reset(false)
      -- out.pdf is there now: --yes answers the question about replacing it
      vim.cmd(("Image export %s --yes --out=%s/out.pdf"):format(set, dir))
      starts(1)
      H.eq(#asked, 0, "folder: the yes holds for these versions of the files")
    end

    -- ── pdfport.nvim does not get it unasked either ─────────────────────────
    do
      local got = {}
      package.loaded["pdfport"] = {
        can_create = function()
          return true
        end,
        create = function(opts)
          got[#got + 1] = opts.inputs[1]
        end,
      }
      local path = file(HELD)
      reset(false)
      images.export(path)
      H.eq(#asked, 1, "pdfport: asks")
      H.eq(#got, 0, "pdfport: No hands nothing on")
      reset(true)
      images.export(path)
      H.eq(got[1], path, "pdfport: Yes hands the file on, by its own name")
      package.loaded["pdfport"] = {}
    end

    -- ── without a command: images.convert itself ────────────────────────────
    for name, call in
      vim.spairs({
        resize = function(path, cb)
          convert.resize(path, "50%", cb)
        end,
        optimise = function(path, cb)
          convert.optimise(path, nil, cb)
        end,
        to_format = function(path, cb)
          convert.to_format(path, "webp", cb)
        end,
        to_pdf = function(path, cb)
          convert.to_pdf(path, function(ok, res)
            cb(ok and res or nil, res)
          end)
        end,
        to_pdf_multi = function(path, cb)
          convert.to_pdf_multi({ path }, nil, function(ok, res)
            cb(ok and res or nil, res)
          end)
        end,
        redact = function(path, cb)
          convert.redact(path, { { x1 = 1, y1 = 1, x2 = 2, y2 = 2 } }, cb)
        end,
        png_to_temp = function(path, cb)
          convert.png_to_temp(path, "webp", cb)
        end,
      })
    do
      reset()
      local out, why = nil, nil
      call(file(HELD, "png"), function(a, b)
        out, why = a, b
      end)
      H.eq(out, nil, name .. ": refused")
      H.contains(why or "", svg.OUTSIDE, name .. ": ... with the reason")
      H.eq(#started, 0, name .. ": ... before anything is started")
      reset()
      local photo = file(testcard, "png")
      call(photo, function() end)
      H.eq(starts(1), 1, name .. ": a photo goes on")
      H.eq(input(), "png:" .. photo, name .. ": ... by its format")
    end

    -- ── redact and replace never read a drawing ─────────────────────────────
    for _, ext in ipairs({ "svg", "svgz" }) do
      for name, run in vim.spairs({ redact = images.redact, replace = images.replace }) do
        local path = file(ext == "svg" and HELD or "\31\139\8\0", ext)
        reset(true)
        run(path)
        settle()
        H.eq(#started + #asked, 0, ("%s, .%s: refused, not asked"):format(name, ext))
        H.ok(told("error ", ""), ("%s, .%s: ... and that is said"):format(name, ext))
        H.eq(beside(path), 1, ("%s, .%s: ... nothing written"):format(name, ext))
      end
    end
    do
      reset(true)
      H.eq(images.redact(file(HELD, "png")), false, "redact: a drawing under the name of a photo is refused")
      H.eq(#started, 0, "redact: ... and not read")
      H.ok(told("error ", "known by its first bytes"), "redact: ... with the reason")
    end

    -- ── the keys of the zen window ──────────────────────────────────────────
    do
      local zen, terminal = require("images.zen"), require("images.terminal")
      local capability, draw = terminal.capability, terminal.draw
      terminal.capability = function()
        return { ok = true }
      end
      terminal.draw = function()
        return true
      end
      local path = file(HELD)
      -- converted at another time: shown from the cache, without a question
      local png = vim.fs.dirname(assert(convert.to_png(file(CLEAN))))
      local version = require("images.cache").version(assert(vim.uv.fs_stat(path)))
      H.write(png .. "/" .. vim.fn.sha256(path .. ":" .. version) .. ".png", testcard)
      reset(false)
      H.ok(zen.open(path), "zen: a drawing converted before is shown")
      H.eq(#asked, 0, "zen: ... without a question")
      settle()
      -- a drawing has no size of its own there, so there is no part to cut out
      reset(true)
      zen.zoom(2)
      for name, key in vim.spairs({ save = zen.save, yank = zen.yank }) do
        H.eq(key(), false, name .. ": nothing to do for a drawing")
      end
      settle()
      H.eq(#started + #asked + #copied, 0, "zen: no key reads the drawing anew")
      zen.close()
      terminal.capability, terminal.draw = capability, draw
    end
    exts[#exts] = nil
  end
  local passed, failure = pcall(H.tmpdir, body)
  restore()
  if not passed then error(failure, 0) end

  -- ── the real ImageMagick ──────────────────────────────────────────────────
  if not proc.has_magick() then
    print("n/a  whether the files are still made needs ImageMagick (magick)")
    return
  end
  H.tmpdir(function(dir)
    H.write(dir .. "/red.png", testcard)
    H.write(dir .. "/clean.svg", CLEAN)
    H.write(dir .. "/held.svg", (HELD:gsub("a%.png", function()
      return dir .. "/red.png"
    end)))
    local function made(path)
      local out, why, done
      convert.to_format(path, "png", function(a, b)
        out, why, done = a, b, true
      end)
      vim.wait(20000, function()
        return done
      end, 10)
      return out and (require("images.pixels").read(out) or {}).width, why
    end
    H.eq(made(dir .. "/clean.svg"), 40, "clean.svg: made without a question")
    local width, why = made(dir .. "/held.svg")
    H.eq(width, nil, "held.svg: not made")
    H.eq(why, svg.OUTSIDE, "held.svg: ... with the reason")
    svg.admit_write({ dir .. "/held.svg" }, true, function()
      width, why = made(dir .. "/held.svg")
      H.eq(width, 40, "held.svg: made once the user gave its name: " .. tostring(why))
    end)
  end)
end
