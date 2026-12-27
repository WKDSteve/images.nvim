---@module 'images.bindings.usrcmds'
---@brief Registers `:Image [subcommand] [options?]` via lib.nvim's composer.
---@description
--- One verb with routes rather than a family of flat commands: `<Tab>`
--- completion, typed arguments and documentation generation all come from the
--- same spec and cannot drift apart.
---
--- Range: `range = true` sits on the verb, not on an individual route — the
--- composer logic only picks up the first `range` value it finds for the whole
--- spec (verb-wide or route-wide) anyway, so a mix would be misleading.
--- `ctx.range.range > 0` distinguishes a genuine ranged invocation
--- (`:'<,'>Image …`) from one without, where `line1`/`line2` would otherwise
--- point at the current line without that being the intent.

local M = {}

local composer = require("lib.nvim.bindings.usercmd.composer")
local expand_path = require("lib.nvim.cross.fs.expand_path")

-- Like the built-in FILE (readable file, <Tab> file completion), but
-- additionally permitting an http(s) URL — for `:Image show <url>` with
-- `display.remote.enabled` on. Whether remote images are actually downloaded is
-- `images.remote`'s decision at runtime; the only point here is that a URL gets
-- past the argument at all, rather than being rejected in validation as "not a
-- readable file".
composer.register_type("IMAGE_TARGET", {
  -- The line lib.nvim's option float shows for the `[path]` of `:Image show`.
  desc = "Image file, or http(s) URL with display.remote.enabled",
  validate = function(raw)
    if require("images.remote").is_remote(raw) then return true, raw, nil end
    -- expand_path, not vim.fn.expand (SEC-34): `raw` is the raw
    -- `:Image show <target>` argument the user typed.
    local expanded = expand_path(raw)
    local p = vim.fn.fnamemodify(expanded, ":p")
    if vim.fn.filereadable(p) ~= 1 then
      return false, nil, ("'%s' is not a readable file or URL"):format(require("images.remote").scrub(raw))
    end
    return true, expanded, nil
  end,
  complete = function(arg_lead)
    -- Names are literal there; a lib.nvim without the function offers nothing.
    local ok, complete_path = pcall(require, "lib.nvim.fs.complete_path")
    return ok and complete_path(arg_lead, "file") or {}
  end,
})

-- FILE for the commands that need a file on disk: an address gets the reason instead of "not a readable file", and
-- without the password or token it may hold.
local FILE = assert(require("lib.nvim.bindings.usercmd.composer.argtypes").get("FILE"))
composer.register_type("IMAGE_FILE", {
  desc = "Image file on disk",
  validate = function(raw)
    local remote = require("images.remote")
    if remote.is_remote(raw) then
      return false, nil, ("'%s' is a picture from the net, this needs a file on disk"):format(remote.label(raw))
    end
    return FILE.validate(raw)
  end,
  complete = FILE.complete,
})

-- PATH for `:Image export`, but a folder or file really called `$NAME` comes before what the variable holds.
composer.register_type("IMAGE_EXPORT", {
  desc = "Image file, directory or glob such as shots/*.png",
  validate = function(raw)
    local literal = require("images.export_set").literal(raw)
    if literal then return true, literal, nil end
    return require("lib.nvim.bindings.usercmd.composer.argtypes").get("PATH").validate(raw)
  end,
  complete = function(arg_lead)
    return require("lib.nvim.bindings.usercmd.composer.argtypes").get("PATH").complete(arg_lead)
  end,
})

-- The three scope words of `:Image pickers` and `:Image compare` (see `images.browse.roots`), with
-- the line the option float shows for each.
local SCOPE_DESC = {
  cwd = "Current working directory",
  cfile = "Folder of the current buffer's file",
  path = "The directory given next",
}

--- A path argument for the functions of `images`, which expand `$NAME` in what they get: the composer has done
--- that already. What it made of the argument is handed on as an absolute path, which stays as it is.
---@param path string|nil
---@return string|nil
local function expanded_once(path)
  if not path or not path:find("[$%%~]") or path:match("^[/\\]") or path:match("^%a:") then return path end
  local absolute = vim.uv.cwd() .. "/" .. path
  return vim.uv.fs_stat(absolute) and absolute or path
end

--- Whether `ctx.range` carries an actually specified range.
---@param ctx table
---@return boolean
local function has_range(ctx)
  return ctx.range ~= nil and ctx.range.range > 0
end

--- Register `:Image …`.
---@param cfg ImagesNvim.Config
---@return nil
function M.register(cfg)
  composer.verb(cfg.command, {
    desc = ":Image — show, compare and insert images in the terminal",
    range = true,
    -- A word no argument takes is refused instead of dropped: `clear all` must not clear.
    -- Paths are `greedy`, so their blanks are no surplus.
    strict = true,

    -- Bare `:Image` shows the image under the cursor -- the most common case
    -- needs no subcommand. Given a range (`:'<,'>Image`) it becomes a gallery
    -- of the images inside it instead of a single display.
    default = function(ctx)
      local images = require("images")
      if has_range(ctx) then
        images.gallery_range(ctx.range.line1, ctx.range.line2)
      else
        images.hover()
      end
    end,

    routes = {
      {
        path = { "show" },
        args = { { name = "path", type = "IMAGE_TARGET", optional = true, greedy = true } },
        desc = "Show an image (without a path: the one under the cursor); an http(s) URL too with display.remote.enabled",
        run = function(ctx)
          local images = require("images")
          if ctx.args.path then
            images.show(expanded_once(ctx.args.path), { typed = true })
          else
            images.hover()
          end
        end,
      },

      {
        path = { "list" },
        -- A range restricts the choice to the selection rather than searching
        -- the whole buffer.
        desc = "List the images in the buffer (or in the selection) and show one",
        run = function(ctx)
          local images = require("images")
          if has_range(ctx) then
            images.list(ctx.range.line1, ctx.range.line2)
          else
            images.list(nil, nil)
          end
        end,
      },

      {
        path = { "gallery" },
        args = {
          {
            name = "columns",
            type = "NUMBER",
            optional = true,
            desc = "Columns in the grid (default: picked from the image count)",
          },
        },
        -- A range narrows this to the images inside it rather than every
        -- image in the buffer -- the same scoping `list` uses, but rendered
        -- straight as a gallery instead of offered as a choice.
        desc = "Show the buffer's (or the selection's) images side by side",
        run = function(ctx)
          local images = require("images")
          local columns = tonumber(ctx.args.columns)
          if has_range(ctx) then
            images.gallery_range(ctx.range.line1, ctx.range.line2, columns)
          else
            images.gallery(nil, columns)
          end
        end,
      },

      {
        path = { "next" },
        desc = "Jump to the buffer's next image and show it",
        run = function()
          require("images").step(1)
        end,
      },

      {
        path = { "prev" },
        desc = "Jump to the buffer's previous image and show it",
        run = function()
          require("images").step(-1)
        end,
      },

      {
        path = { "info" },
        args = { { name = "path", type = "IMAGE_FILE", optional = true, greedy = true } },
        desc = "An image's format, dimensions and size",
        run = function(ctx)
          require("images").info(expanded_once(ctx.args.path))
        end,
      },

      {
        path = { "paste" },
        -- `[mode] [name]`: the first word is a link-path mode when it is one of
        -- env|abs|rel|repos|absolute|relative (the same as `path=...`, shorter),
        -- otherwise it is the file name, exactly as before the mode words
        -- existed. A file literally named like a mode word: `:Image paste
        -- rel env` (mode, then name) or `name=` is not needed.
        args = {
          {
            name = "mode",
            type = "STRING",
            optional = true,
            values = { "env", "abs", "rel", "repos" },
            desc = "Link path style; any other first word is the file name",
            enum_desc = {
              env = "Rooted at an env variable such as $REPOS_DIR",
              abs = "Full path with forward slashes",
              rel = "Relative to the document",
              repos = "Relative to $REPOS_DIR",
            },
          },
          {
            name = "name",
            type = "STRING",
            optional = true,
            -- a file name may hold blanks: `my shot` must not become `my`
            greedy = true,
            desc = "File name for the image, saved as .png (skips the name prompt)",
          },
        },
        -- Bare `key=value`, not a `--flag`: a path prefix is the common case
        -- (a custom one especially) and would just be noise behind a dash --
        -- see media.nvim's `:Media dashboard path=<dir>` for the same
        -- reasoning. `values` only seeds completion; any other string
        -- (a custom prefix) is still accepted, see images.paste.resolve_link_path.
        kv = {
          {
            key = "path",
            type = "STRING",
            values = { "relative", "absolute", "repos" },
            desc = "Link path style: relative, absolute, repos, env or a custom prefix",
            enum_desc = {
              relative = "Relative to the document",
              absolute = "Full path with forward slashes",
              repos = "Relative to $REPOS_DIR",
            },
          },
        },
        bang = true,
        desc = "Save an image from the clipboard and link it: :Image paste [env|abs|rel|repos] [name]; with {name} named directly instead of the configured name prompt (an existing file of that name is asked about, `!` replaces it); the mode word (or path=relative|absolute|repos|env|<prefix>) picks the link path (default: paste.default_path_mode, asked interactively when that is false)",
        run = function(ctx)
          local first, second = ctx.args.mode, ctx.args.name
          local mode = (ctx.kv or {}).path
          local name = first
          if first and require("images.paste").MODE_WORDS[first] then
            mode = mode or first
            name = second
          elseif second then
            -- no mode word, so the whole line is the name, with the blanks as typed
            local gap = (ctx.raw.args or ""):match(vim.pesc(first) .. "([ \t]+)") or " "
            name = first .. gap .. second
          end
          -- `:'<,'>Image paste`: the selected text becomes the alt text and is replaced by the link.
          local paste = require("images.paste")
          local sel = has_range(ctx) and paste.range_is_selection(ctx.range.line1, ctx.range.line2) and paste.visual_selection()
            or nil
          require("images").paste(name, nil, mode, sel, ctx.bang == true)
        end,
      },

      {
        path = { "screenshot" },
        desc = "Capture a screen selection interactively, save it and link it",
        run = function()
          require("images").screenshot()
        end,
      },

      {
        path = { "replace" },
        args = { { name = "path", type = "IMAGE_FILE", optional = true, greedy = true } },
        desc = "Replace an existing image with the clipboard contents",
        run = function(ctx)
          require("images").replace(expanded_once(ctx.args.path))
        end,
      },

      {
        path = { "export" },
        bang = true,
        -- not FILE: a glob is not a readable file, the handler decides what the token names
        args = { { name = "path", type = "IMAGE_EXPORT", optional = true, greedy = true } },
        flags = {
          {
            name = "out",
            type = "STRING",
            desc = "Target PDF for a multi-page export (default: next to the first image)",
          },
          {
            name = "yes",
            bool = true,
            desc = "Do not ask before exporting a large set (export.confirm_over) or replacing an existing PDF (`!` replaces unasked too)",
          },
        },
        desc = "Export an image as a PDF next to the source file; with a range (:'<,'>Image export [--out=<pdf>]) or a directory/glob (:Image export shots/*.png) all those images become one multi-page PDF",
        run = function(ctx)
          if has_range(ctx) then
            require("images").export_range(
              ctx.range.line1,
              ctx.range.line2,
              ctx.flags.out,
              { yes = ctx.flags.yes, overwrite = ctx.bang == true }
            )
            return
          end
          require("images").export(
            expanded_once(ctx.args.path),
            ctx.flags.out,
            { yes = ctx.flags.yes, typed = ctx.args.path ~= nil, overwrite = ctx.bang == true }
          )
        end,
      },

      {
        path = { "scale" },
        bang = true,
        args = {
          {
            name = "size",
            type = "STRING",
            values = { "50%", "25%", "800x600", "1280x", "x720" },
            desc = "New size: percent (50%) or pixels (800x600, 800x, x600)",
            enum_desc = {
              ["800x600"] = "Fit inside 800 x 600 px, keeping the ratio",
              ["1280x"] = "1280 px wide, the height follows",
              ["x720"] = "720 px high, the width follows",
            },
          },
          { name = "path", type = "IMAGE_FILE", optional = true, greedy = true },
        },
        desc = "Write a resized copy next to the source (photo.png -> photo.scaled.png); needs ImageMagick",
        run = function(ctx)
          require("images").scale(
            ctx.args.size,
            expanded_once(ctx.args.path),
            { typed = ctx.args.path ~= nil, overwrite = ctx.bang == true }
          )
        end,
      },

      {
        path = { "optimise" },
        bang = true,
        args = { { name = "path", type = "IMAGE_FILE", optional = true, greedy = true } },
        flags = {
          {
            name = "quality",
            short = "q",
            type = "NUMBER",
            desc = "Quality 1-100 for lossy formats; default: the source's own",
          },
        },
        desc = "Write a smaller copy next to the source: metadata stripped, best compression (photo.png -> photo.optimised.png); needs ImageMagick",
        run = function(ctx)
          require("images").optimise(
            expanded_once(ctx.args.path),
            { quality = ctx.flags.quality, typed = ctx.args.path ~= nil, overwrite = ctx.bang == true }
          )
        end,
      },

      {
        path = { "convert" },
        bang = true,
        args = {
          -- The enum is computed at registration time from the configured
          -- extensions, the same way `:Image draw` takes its positions from
          -- images.scale -- so adding a display format adds a target here too.
          {
            name = "format",
            type = "STRING",
            enum = require("images.convert").target_formats(),
            desc = "Target format: pdf or one of the configured image types",
          },
          { name = "path", type = "IMAGE_FILE", optional = true, greedy = true },
        },
        desc = "Write a copy in another format, same stem (photo.jpg -> photo.png); `pdf` takes the same route as :Image export",
        run = function(ctx)
          require("images").convert(
            ctx.args.format,
            expanded_once(ctx.args.path),
            { typed = ctx.args.path ~= nil, overwrite = ctx.bang == true }
          )
        end,
      },

      {
        path = { "ocr" },
        args = { { name = "path", type = "IMAGE_FILE", optional = true, greedy = true } },
        flags = {
          -- A flag rather than a second positional: `:Image ocr deu` would
          -- otherwise be indistinguishable from a file called "deu", and the
          -- language is the rarer of the two arguments anyway.
          {
            name = "lang",
            short = "l",
            type = "STRING",
            desc = "Tesseract language code, e.g. deu; default: ocr.lang",
          },
          -- Optional value: a bare `--upscale` must not swallow the path that may follow it.
          {
            name = "upscale",
            type = "STRING",
            optional_value = true,
            desc = "Enlarge with ImageMagick before recognition: bare = 2x, =N = factor N; default: ocr.upscale",
          },
        },
        desc = "Read the text out of an image into a scratch buffer (tesseract); --lang=<code> overrides ocr.lang, --upscale[=N] enlarges first",
        run = function(ctx)
          local upscale = ctx.flags.upscale
          if type(upscale) == "string" then
            local n = tonumber(upscale)
            if not n then
              require("lib.nvim.notify").create("[images]").error(("--upscale expects a number, got '%s'"):format(upscale))
              return
            end
            upscale = n
          end
          require("images").ocr(
            expanded_once(ctx.args.path),
            { lang = ctx.flags.lang, upscale = upscale, typed = ctx.args.path ~= nil }
          )
        end,
      },

      {
        path = { "redact" },
        args = { { name = "path", type = "IMAGE_FILE", optional = true, greedy = true } },
        desc = "Open an image in redaction mode: mark boxes and black them out, the original stays",
        run = function(ctx)
          require("images").redact(expanded_once(ctx.args.path))
        end,
      },

      {
        path = { "pickers" },
        args = {
          {
            name = "scope",
            type = "STRING",
            enum = { "cfile", "cwd", "path" },
            optional = true,
            desc = "Where to look for images (default: cwd)",
            enum_desc = SCOPE_DESC,
          },
          {
            name = "dir",
            type = "DIR",
            optional = true,
            greedy = true,
            desc = "Directory to search (only used with scope path)",
          },
        },
        desc = "Browse images below cfile/cwd/path (live preview with snacks.picker)",
        run = function(ctx)
          require("images").browse(ctx.args.scope, ctx.args.dir)
        end,
      },

      {
        path = { "orphans" },
        desc = "Find images in the target directory with no link, and optionally move one to the trash (with `!`: delete it for good)",
        bang = true,
        run = function(ctx)
          require("images").orphans({ permanent = ctx.bang == true })
        end,
      },

      {
        path = { "orphans", "cancel" },
        desc = "Stop the search for unused images that is running",
        run = function()
          require("images.orphan_job").cancel()
        end,
      },

      {
        path = { "calibrate" },
        desc = "Measure this terminal's image placement (test card, nudged into place); the result is stored",
        run = function()
          require("images.calibrate").run()
        end,
      },

      {
        path = { "debug" },
        args = {
          {
            name = "mode",
            type = "STRING",
            enum = { "report", "columns", "float", "disarm" },
            desc = "Which placement measurement to run",
            enum_desc = {
              report = "Record every draw; run again to print the log",
              columns = "Draw at four columns to tell offset from scale error",
              float = "Draw into a float, marked at its reported corner",
              disarm = "Undo report's instrumentation and drop its log",
            },
          },
          { name = "path", type = "IMAGE_FILE", optional = true, greedy = true },
        },
        desc = "Measure image placement: report (log draws), columns (constant vs. scaling offset), float (is a window where it says it is), disarm (undo report's instrumentation)",
        run = function(ctx)
          local debug = require("images.debug")
          local mode = ctx.args.mode
          if mode == "columns" then
            debug.columns(ctx.args.path)
          elseif mode == "float" then
            debug.float(nil, nil, ctx.args.path)
          elseif mode == "disarm" then
            debug.disarm()
          else
            debug.report()
          end
        end,
      },

      {
        path = { "compare" },
        args = {
          {
            name = "scope",
            type = "STRING",
            enum = { "cfile", "cwd", "path" },
            optional = true,
            desc = "Where to look for images (default: cwd)",
            enum_desc = SCOPE_DESC,
          },
          {
            name = "dir",
            type = "DIR",
            optional = true,
            greedy = true,
            desc = "Directory to search (only used with scope path)",
          },
        },
        desc = "Pick two images below cfile/cwd/path and compare them side by side",
        run = function(ctx)
          require("images").compare(ctx.args.scope, ctx.args.dir)
        end,
      },

      {
        path = { "zen" },
        args = { { name = "path", type = "IMAGE_TARGET", optional = true, greedy = true } },
        desc = "Show an image large, in a window with zoom, selection and paging; a URL too",
        run = function(ctx)
          require("images").zen(expanded_once(ctx.args.path), { typed = ctx.args.path ~= nil })
        end,
      },

      {
        path = { "draw" },
        args = {
          {
            name = "position",
            type = "STRING",
            enum = require("images.scale").POSITIONS,
            desc = "Where in the current window the image goes",
            enum_desc = { full = "Fill the whole window" },
          },
          { name = "path", type = "IMAGE_FILE", optional = true, greedy = true },
        },
        desc = "Draw an image at a named position in the current window (without a path: the one under the cursor)",
        run = function(ctx)
          require("images").draw(nil, ctx.args.position, expanded_once(ctx.args.path), nil, ctx.args.path ~= nil)
        end,
      },

      {
        path = { "pin" },
        desc = "Pin the display — no clearing on cursor movement",
        run = function()
          require("images").pin()
        end,
      },

      {
        path = { "selftest" },
        desc = "Draw the test card and print the terminal probe's result; you judge whether the card is visible",
        run = function()
          require("images").selftest()
        end,
      },

      {
        path = { "check" },
        desc = "Check whether this terminal can display images",
        run = function()
          require("images").recheck()
        end,
      },

      {
        path = { "clear" },
        desc = "Remove the displayed images",
        run = function()
          require("images").clear()
        end,
      },
    },
  })
end

return M
