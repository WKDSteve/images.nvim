---@module 'images.health'
---@brief `:checkhealth images`

local M = {}

--- An info line with the advice `vim.health.info` has no parameter for.
---
--- `warn` and `error` take advice as varargs and render it under the message;
--- `info` takes the message and nothing else, so a second argument is dropped
--- on the floor -- the three tesseract install hints below never reached a
--- `:checkhealth`. They are rendered into the message here instead, in the
--- shape `vim.health` gives a warning's advice, so both lines read alike.
---@param msg string
---@param advice string[]|nil rendered under the message, one line each
---@return nil
local function h_info(msg, advice)
  if advice and #advice > 0 then msg = msg .. "\n- ADVICE:\n  - " .. table.concat(advice, "\n  - ") end
  vim.health.info(msg)
end

--- Can this Neovim send a picture at all. 0.11 cannot and is supported all the same: a warning there, an error on a
--- Neovim that should have the function. Exported for a spec, like `check_terminal`.
---@return nil
function M.check_output()
  if vim.api.nvim_ui_send then
    vim.health.ok("`nvim_ui_send` available — images can be drawn")
  elseif vim.fn.has("nvim-0.12") == 0 then
    vim.health.warn(
      "`nvim_ui_send` is missing: pictures are drawn from Neovim 0.12 on",
      { "update to Neovim 0.12 or later for pictures — docs/installation.md lists what works on 0.11" }
    )
  else
    vim.health.error(
      "`nvim_ui_send` is missing, though Neovim has it since 0.12",
      { "check this Neovim build — without this API no image can be drawn" }
    )
  end
end

--- The terminal check, exported so a spec can drive it with a stubbed `vim.health`.
---@return nil
function M.check_terminal()
  -- The same check, with the same `force`, that runs before drawing — a second
  -- heuristic (or `false` here) would drift apart from it: a user who set
  -- `display.assume_supported` would be told to set it, and the "being assumed"
  -- branch below could never be reached.
  local terminal = require("images.terminal")
  local cap = terminal.capability(require("images.config").get().display.assume_supported)
  local said = terminal.describe(cap, require("images.xtversion").status())

  if cap.ok and cap.terminal then
    vim.health.ok(said)
  elseif cap.ok then
    vim.health.warn(said, {
      "Unset `display.assume_supported` if images fail to render — your terminal may not speak OSC 1337.",
    })
  else
    vim.health.warn((cap.reason or "terminal not recognised") .. "\n" .. said, {
      cap.hint or "",
      "images.nvim needs a terminal that speaks the iTerm2 protocol (OSC 1337).",
    })
  end

  -- The environment and the terminal's own reply disagree: the reply decided,
  -- but a wrong variable is worth knowing about (inherited from another
  -- terminal, or forwarded over SSH from a different one).
  if cap.conflict then vim.health.warn(cap.conflict) end

  if cap.hint and cap.ok then vim.health.warn(cap.hint) end
end

---@return nil
local function check_clipboard()
  local executable = require("lib.nvim.cross.executable")

  if require("lib.nvim.cross.platform.is_windows")() then
    if executable.exists("powershell.exe") then
      vim.health.ok("`powershell.exe` found — `:Image paste` available")
    else
      vim.health.warn("`powershell.exe` not found — `:Image paste` will not work", {
        "`powershell.exe` ships with Windows; check that it is on `$PATH`.",
      })
    end
    return
  end

  if require("lib.nvim.cross.platform.is_macos")() then
    if executable.exists("pngpaste") then
      vim.health.ok("`pngpaste` found — `:Image paste` available")
    else
      vim.health.warn("`pngpaste` is missing", { "brew install pngpaste" })
    end
    return
  end

  if executable.exists("wl-paste") then
    vim.health.ok("`wl-paste` found — `:Image paste` available")
  elseif executable.exists("xclip") then
    vim.health.ok("`xclip` found — `:Image paste` available")
  else
    vim.health.warn("neither `wl-paste` nor `xclip` found — `:Image paste` will not work", {
      "apt install wl-clipboard  (Wayland)  /  apt install xclip  (X11)",
    })
  end
end

---@return nil
local function check_screenshot()
  local screenshot = require("images.screenshot")
  if screenshot.available() then
    if require("lib.nvim.cross.platform.is_windows")() then
      vim.health.ok("Snipping Tool (`ms-screenclip:`) available — `:Image screenshot`")
    else
      vim.health.ok("`:Image screenshot` available")
    end
  else
    -- info rather than warn: :Image paste remains the unchanged route, and
    -- without screenshot-capable tools only that one extra command is missing.
    vim.health.info(screenshot.unavailable_reason() .. " — `:Image screenshot` stays off, `:Image paste` keeps working")
  end
end

--- Which ImageMagick is used, or what stays off without one. Exported for the spec.
---@return nil
function M.check_imagemagick()
  local bin = require("images.proc").magick_bin()
  if bin then
    vim.health.ok(
      (bin == "magick" and "`magick`" or "`convert` and `identify` (ImageMagick 6)")
        .. " found — SVG display, the format name in `:Image info`, `:Image export`, `:Image redact`, `:Image scale`, `:Image optimise` and `:Image convert` available"
    )
  else
    -- Not `vim.health.warn`: ImageMagick improves info/compare/SVG but is not a
    -- prerequisite for them (a deliberate guardrail) --
    -- `info` merely lacks the format name (dimensions come from the file header,
    -- see `images.pixels`; not for SVG), `compare` shows a pair with such a
    -- file at the same size, and SVGs report a clear error when drawn rather
    -- than failing silently. `:Image redact` and the three file operations
    -- (`scale`/`optimise`/`convert`) are the explicit exception to that
    -- guardrail: all of them run exclusively through `magick`, with no
    -- fallback -- an image operation without an image library is not a
    -- degraded feature, it is no feature.
    vim.health.info(
      "`magick` not found — SVG display stays off, and with it the dimensions of SVG files; `:Image info` shows no format name; `:Image redact`/`scale`/`optimise`/`convert` require `magick`, `:Image export` needs `magick` or pdfport.nvim; everything else works"
    )
  end
end

---`ocr.upscale` is only an improvement (see images.ocr), so a missing
---`magick` or an implausible factor is a warning here, not an error -- but it
---belongs next to the other OCR dependencies rather than only surfacing as a
---notice on every `:Image ocr`.
---@return nil
function M.check_ocr_upscale()
  local value = require("images.config").get().ocr.upscale
  local factor, problem = require("images.ocr").upscale_factor(value)
  if problem then
    vim.health.warn(problem .. "; images are read at their original size")
    return
  end
  if not factor then return end
  if not require("images.proc").has_magick() then
    vim.health.warn("`ocr.upscale` is set but `magick` is missing; images are read at their original size", {
      "install ImageMagick, or set `ocr.upscale = false`",
    })
    return
  end
  vim.health.ok(("`ocr.upscale` = %s — images are enlarged %sx with `magick` before OCR"):format(tostring(value), factor))
end

---@return nil
local function check_ocr()
  local ocr = require("images.ocr")
  local bin = ocr.bin()
  if not bin then
    h_info("`tesseract` not found — `:Image ocr` stays off; nothing else is affected", {
      "winget install UB-Mannheim.TesseractOCR  (Windows)",
      "apt install tesseract-ocr  /  brew install tesseract",
      "installed somewhere unusual? set `ocr.bin` to its path",
    })
    return
  end

  -- The path is worth printing rather than a bare "found": on Windows this is
  -- routinely the well-known-directory probe rather than PATH (see
  -- images.ocr), and "found" alone would hide that the shell still cannot run
  -- `tesseract` -- which is exactly the confusion the probe exists to defuse.
  vim.health.ok(("`%s` found — `:Image ocr` available"):format(bin))
  M.check_ocr_upscale()

  local langs = ocr.languages()
  if #langs == 0 then
    vim.health.warn("tesseract reports no language data — `:Image ocr` will fail on every image", {
      "the language packages install separately from the binary",
      "apt install tesseract-ocr-deu  /  brew install tesseract-lang",
    })
    return
  end

  local configured = require("images.config").get().ocr.lang
  vim.health.info(("language data installed: %s"):format(table.concat(langs, ", ")))

  -- `ocr.lang` may name several at once ("deu+eng"), so each part is checked
  -- on its own -- a single missing half fails the whole call in tesseract.
  local missing = {}
  for _, part in ipairs(vim.split(configured or "eng", "+", { plain = true, trimempty = true })) do
    if not vim.tbl_contains(langs, part) then missing[#missing + 1] = part end
  end
  if #missing > 0 then
    vim.health.warn(("`ocr.lang` = %q, but %s is not installed"):format(configured, table.concat(missing, ", ")), {
      "install the missing language data, or set `ocr.lang` to one of the above",
    })
  else
    vim.health.ok(("`ocr.lang` = %q — installed"):format(configured))
  end
end

---Whether a PDF entry can be drawn as a page (`images.pdf`, consumed by
---`images.integrations.picker`). Three separate states with three separate
---fixes -- switched off, pdfport.nvim missing, poppler missing -- so they are
---reported separately rather than as one "unavailable".
---@return nil
local function check_pdf()
  local cfg = require("images.config").get()
  if (cfg.pdf or {}).enabled == false then
    vim.health.info("PDF pages: switched off in setup() — `pdf = { enabled = false }`")
    return
  end

  local ok_pdfport, pdfport = pcall(require, "pdfport")
  if not ok_pdfport or type(pdfport.render_page) ~= "function" then
    h_info("`pdfport.nvim` not present — a PDF entry keeps a host's own preview", {
      "https://github.com/WKDSteve/pdfport.nvim draws its first page instead",
    })
    return
  end

  if not require("lib.nvim.cross.executable").exists("pdftoppm") then
    vim.health.warn("`pdftoppm` not found — pdfport.nvim is installed but cannot rasterize", {
      "apt install poppler-utils  /  brew install poppler  /  scoop install poppler",
    })
    return
  end

  vim.health.ok(
    ("`pdfport.nvim` + `pdftoppm` found — a PDF previews as page %d at %d dpi"):format(
      require("images.pdf").page(),
      require("images.pdf").dpi()
    )
  )
end

---@return nil
local function check_config()
  local found = require("images.config").issues()
  if #found == 0 then return end
  vim.health.warn("setup() rejected option(s):\n- " .. table.concat(found, "\n- "))
end

---@return nil
local function check_calibration()
  local _, err = require("images.calibration").load()
  if not err then return end
  vim.health.warn(err, {
    "the previous file was preserved next to it with a `.corrupt` suffix",
    "run `:Image calibrate` again to replace it with a fresh measurement",
  })
end

---@return nil
local function check_deps()
  if pcall(require, "lib.nvim.bindings.usercmd.composer") then
    vim.health.ok("`lib.nvim` found")
    if not pcall(require, "lib.nvim.buffer.hold") then
      vim.health.error("`lib.nvim` is too old: `lib.nvim.buffer.hold` is missing, pasting an image will fail", {
        "update WKDSteve/lib.nvim",
      })
    end
    local ok_async, async = pcall(require, "lib.nvim.async")
    if not (ok_async and type(async.shared) == "function") then
      vim.health.error("`lib.nvim` is too old: `lib.nvim.async.shared` is missing, previewing a PDF page will fail", {
        "update WKDSteve/lib.nvim",
      })
    end
  else
    vim.health.error("`lib.nvim` is missing", { "add WKDSteve/lib.nvim as a dependency" })
  end

  if pcall(require, "markdown.util.path") then
    vim.health.ok("`markdown.nvim` found — its path resolver will be used")
  else
    vim.health.info("`markdown.nvim` not present — the internal path resolution will be used")
  end
end

---@internal
--- Whether an optional plugin is installed, asked without loading it: a `require` under lazy.nvim runs its
--- `config`, and a report must not start plugins.
---@param mod string
---@param repo string  the name lazy.nvim lists the plugin under
---@return boolean
local function installed(mod, repo)
  local ok, req = pcall(require, "lib.nvim.require")
  if ok and type(req.installed) == "function" then return req.installed(mod, { repo = repo }) end
  return (pcall(require, mod))
end

---gopath.nvim finds the picture behind a path `<cfile>` cannot resolve (`display.gopath_fallback`) and
---shortens env links on paste. Exported for the spec.
---@return nil
function M.check_gopath()
  if installed("gopath.resolve", "gopath.nvim") then
    vim.health.ok("`gopath.nvim` found — a path it resolves under the cursor previews too")
  else
    vim.health.info(
      "`gopath.nvim` not present — no preview for a path only gopath resolves (`display.gopath_fallback`), env links are shortened from the named roots only"
    )
  end
end

---@return nil
local function check_picker()
  local engine = require("images.browse").engine()
  if engine then
    vim.health.ok(("`:Image pickers` previews the pictures in the list of `%s` (`lib.nvim.pick`)"):format(engine))
  else
    vim.health.info("this lib.nvim is too old for a preview: `:Image pickers` lists the files without one")
  end
end

---@return nil
---Points to `:Lib deps show images.nvim`. Not a per-tool report: magick,
---tesseract and pdftoppm -- the whole of docs/install.json -- are already
---covered above by M.check_imagemagick()/check_ocr()/check_pdf(), with
---section-specific messages a generic loop would only restate in plainer
---wording. Does nothing when lib.nvim.deps is absent (an older lib.nvim).
local function check_lib_deps()
  local ok, deps_health = pcall(require, "lib.nvim.deps.health")
  if not ok then return end
  vim.health.start("images.nvim: declared tools (lib.nvim.deps)")
  deps_health.pointer_for("images.nvim")
end

---@internal
--- The cell geometry block graphics draw with, and a sample of each so the
--- terminal can answer for itself.
---
--- **The one question here that cannot be answered in code.** Whether a
--- terminal draws sextants is not discoverable from inside Neovim: there is no
--- capability query for "does this font, or this terminal's own block-glyph
--- renderer, cover U+1FB00". WezTerm, Kitty, foot and Windows Terminal draw
--- the Symbols for Legacy Computing block themselves and always have them; a
--- terminal that falls through to the font may not. So this prints a row of
--- each and lets the reader look: solid shapes mean it works, replacement
--- boxes mean it does not, and `cells = "quadrant"` is the answer that always
--- draws.
---@return nil
local function check_blocks()
  local ok, blocks = pcall(require, "images.blocks")
  if not ok then return end
  vim.health.start("images.nvim: block graphics")

  local geo = blocks.geometry()
  vim.health.info(
    ("cell geometry: %s (%dx%d sub-pixels per cell) -- `display.ascii_fallback.cells`"):format(geo.name, geo.cols, geo.rows)
  )

  ---@param chars string[]|nil
  ---@return string
  local function sample(chars)
    if not chars then return blocks.BLOCK:rep(16) end
    local out = {}
    for i = 1, math.min(#chars, 24) do
      out[#out + 1] = chars[i]
    end
    return table.concat(out)
  end

  vim.health.info("half      " .. sample(nil) .. "   (Unicode 1.1)")
  vim.health.info("quadrant  " .. sample(blocks.GEOMETRIES.quadrant.chars) .. "   (Unicode 1.1)")
  vim.health.info("sextant   " .. sample(blocks.GEOMETRIES.sextant.chars) .. "   (Unicode 13)")
  vim.health.info(
    "If a row above shows boxes rather than shapes, this terminal cannot draw that geometry -- set `display.ascii_fallback.cells` to one that renders."
  )
end

--- The zen window's mouse keys (Alt+wheel zoom, middle-button drag) are only
--- reachable when 'mouse' covers normal mode; with it empty no mouse event
--- reaches Neovim at all, and the mappings look present but never fire.
---@return nil
local function check_mouse()
  local mouse = vim.o.mouse or ""
  if mouse:find("[na]") then
    vim.health.ok(("'mouse' = %q — the zen window's mouse keys work"):format(mouse))
  else
    vim.health.warn(
      ("'mouse' = %q — the zen window's mouse keys (Alt+wheel zoom, middle-button drag) never fire"):format(mouse),
      {
        "set mouse=a (or include `n`)",
      }
    )
  end
end

---The disk caches: how many files and how much space each holds, and the limits that sweep them.
---@return nil
local function check_cache()
  local cache = require("images.cache")
  local lim = require("images.config").get().cache or {}
  local parts = {}
  for _, name in ipairs(cache.NAMES) do
    local st = cache.stats()[name]
    parts[#parts + 1] = ("%s: %d files, %s"):format(name, st.count, cache.format_bytes(st.bytes))
  end
  vim.health.info(
    ("disk caches (%s) — swept once per session: older than %s days, then down to %s MB each"):format(
      table.concat(parts, "; "),
      tostring(lim.max_age_days),
      tostring(lim.max_size_mb)
    )
  )
end

---@return nil
function M.check()
  vim.health.start("images.nvim")
  M.check_output()
  M.check_terminal()
  check_clipboard()
  check_screenshot()
  M.check_imagemagick()
  check_mouse()
  check_blocks()
  check_ocr()
  check_pdf()
  check_cache()
  check_config()
  check_calibration()
  check_deps()
  check_picker()
  M.check_gopath()
  check_lib_deps()
end

return M
