# Installation

## Requirements

- **Neovim 0.11+, and 0.12+ for pictures** — they are sent with
  `nvim_ui_send`, which came with Neovim 0.12 (API level 14). See
  [Neovim 0.11](#neovim-011) for what works without it.
- **A terminal that speaks OSC 1337.** WezTerm is the reference; iTerm2 and
  Konsole work too. Terminals without it fall back to coloured block graphics
  (`display.ascii_fallback`), which needs ImageMagick. `:Image check` reports
  what your terminal actually supports, and
  [architecture.md](architecture.md#detection-is-a-heuristic-and-stays-one)
  explains why that answer is a guess rather than a query.
- [`lib.nvim`](https://github.com/WKDSteve/lib.nvim) — **required**.
- [`ui.nvim`](https://github.com/WKDSteve/ui.nvim) — **optional**. Backs
  `:Image list`'s picker when present; falls back to `vim.ui.select` without it
  (`images/init.lua`'s own `kit()` pcalls the require). `:Image compare` has no
  such fallback — its SEARCH->MARKED->COMPARE flow is `ui.kit.compare`, which
  nothing else in the plugin reimplements — so without ui.nvim it reports that
  plainly instead of running (`images.compare` pcalls the require too, just
  with no alternative behind it).
- **A clipboard image reader**, for `:Image paste` only: `wl-paste` (Wayland)
  or `xclip` (X11) on Linux, `pngpaste` on macOS (`brew install pngpaste`),
  `powershell.exe` on Windows — that one ships with the system.
  `:checkhealth images` names the one your platform needs.

## Neovim 0.11

No picture is drawn on 0.11, whatever the terminal, and `assume_supported` does
not change that. What works there:

- block graphics (`display.ascii_fallback`, needs ImageMagick) in place of the
  picture: `:Image`, `:Image gallery`, `:Image zen`
- `:Image paste`, also over a selection and as a link, and `:Image screenshot`
- `:Image convert`, `scale`, `optimise` and `export`, `:Image info`, `:Image ocr`
- the search for orphaned images

`:Image compare` and `:Image redact` have no block graphics and need 0.12.
`:checkhealth images` reports the missing function.

## Optional external tools

Each unlocks a specific thing rather than gating the plugin. ImageMagick is the
one that appears in two roles — an improvement in some places, a hard
requirement in others; the full split is in
[architecture.md](architecture.md#where-imagemagick-is-a-requirement-rather-than-an-improvement).

| Tool | Unlocks | Required for |
| --- | --- | --- |
| **ImageMagick** (`magick`; on Linux and macOS also version 6: `convert` and `identify`). An SVG that carries pictures inside needs `rsvg-convert` as well with the versions 7.1.2-14 to 7.1.2-25, see [troubleshooting](troubleshooting.md#an-svg-with-pictures-inside-is-not-converted) | `:Image info`'s format name, `:Image compare`'s sizes where a file header states none | SVG display, the block-graphics fallback, `:Image redact`, `:Image export` (unless pdfport.nvim is installed), and `:Image scale` / `optimise` / `convert` |
| **`tesseract`** | — | `:Image ocr` |
| **`pdftoppm`** (poppler) | a `.pdf` entry in a host's picker previewing as its first page | — |
| [**pdfport.nvim**](https://github.com/WKDSteve/pdfport.nvim) | makes `:Image export` lossless via `img2pdf` (the export is asynchronous either way); and, with `pdftoppm`, the PDF preview above | — |

`tesseract`'s language data installs separately, per language
(`tesseract-ocr-deu` and friends) — `:checkhealth images` lists what you have.
On Windows the UB-Mannheim installer leaves "Add to PATH" unticked, so a fresh
install routinely looks like no install at all; images.nvim probes
`C:/Program Files/Tesseract-OCR/` anyway, or set `ocr.bin`.

The block-graphics fallback is images.nvim's own (`images.ascii`, two-colour
block characters over extmarks, sextants by default) and needs ImageMagick to read the pixels — it does
**not** shell out to `chafa` or `viu`, which are named in the source only as
the viewers that use the same technique.

`:Lib deps show images.nvim` reports all of it at any time, and the first
`setup()` after installing shows it once by itself
(`deps_popup = false` turns that off).

## lazy.nvim

```lua
{
  "WKDSteve/images.nvim",
  dependencies = { "WKDSteve/lib.nvim" },
  cmd = { "Image" },
  ft = { "markdown", "vimwiki", "norg", "text" },
  opts = {},
}
```

Both triggers, not just `cmd`: the filetypes are what put the hover keymap and
the double-click handler in place in a Markdown buffer you have not run a
command in yet.

## packer.nvim

```lua
use {
  "WKDSteve/images.nvim",
  requires = { "WKDSteve/lib.nvim" }, -- required
  config = function()
    require("images").setup()
  end,
}
```

## vim-plug

```vim
Plug 'WKDSteve/lib.nvim' " required
Plug 'WKDSteve/images.nvim'

lua require("images").setup()
```

## Verifying the installation

```vim
:checkhealth images
:Image check
```

`:Image check` re-runs the terminal detection specifically: it re-reads the
environment variables and reports what decided. If the terminal's name query
(XTVERSION) went unanswered, it is sent again (`display.terminal_probe = false`
switches the query off). OSC 1337 has no capability query, so whether images
really get through only shows when one is drawn.
