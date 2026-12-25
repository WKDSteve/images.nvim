# Glossary

The words this repository uses, explained as far as they matter here. It is not
a manual: each entry says what the term means in images.nvim and where to read
more. How to use the command is in [commands.md](commands.md).

- [Terms of this plugin](#terms-of-this-plugin)
- [Terminal and drawing](#terminal-and-drawing)
- [Neovim](#neovim)
- [Tools and libraries](#tools-and-libraries)

## Terms of this plugin

| Term | Meaning here | More |
| --- | --- | --- |
| **Hover overlay / hover float** | Showing the image of the link under the cursor on request: drawn over the text (`overlay`, the default) or in a small window (`float`). | [FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#hover-overlay--hover-float) |
| **Pin** | Keeping the shown image on screen instead of clearing it on the next cursor move or mode change. | [FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#pin) |
| **Zen window** | One image in a real window, with zoom, pan, paging and cutting out a part. | [FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#zen-full-screen-single-image) |
| **Gallery** | Every image of the buffer or of a selection side by side in a grid. | [FEATURES/BROWSING.md](FEATURES/BROWSING.md#gallery) |
| **Anchor** | The named place in a window where `:Image draw` puts an image: `full`, or one of nine corners, edges and the center. | [FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#positioned-draw-primitive) |
| **Remote image** | A picture behind an `http(s)` address. Loading is off by default; lists show the address until you ask for that one picture. | [FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#remote-image-display) |
| **Path mode** | How `:Image paste` spells the inserted link: `relative`, `absolute`, `env`, `repos` or a prefix of your own. The file is written to the same place in every mode. | [commands.md](commands.md#capturing) |
| **Orphan** | An image file in `paste.dir` that no document of the project links any more. In doubt an image counts as used. | [commands.md](commands.md#image-orphans--image-orphans) |
| **Redact** | Black boxes over parts of a picture, written into a new file; the original stays. | [FEATURES/CAPTURE.md](FEATURES/CAPTURE.md#redact) |

## Terminal and drawing

| Term | Meaning here | More |
| --- | --- | --- |
| **OSC 1337** | The iTerm2 inline-image escape sequence this plugin draws with. WezTerm, iTerm2 and Konsole support it. | [architecture.md](architecture.md) |
| **Kitty graphics protocol** | The other image protocol, which many image plugins use and this one does not: on native Windows it is not drawn from Neovim. | [architecture.md](architecture.md#why-not-snacksimage-or-imagenvim) |
| **Capability detection** | Guessing from environment variables and the terminal's XTVERSION answer whether it draws images. OSC 1337 itself cannot be asked. | [architecture.md](architecture.md#detection-is-a-heuristic-and-stays-one) |
| **Block graphics** (ASCII fallback) | Coloured block characters drawn instead of the picture when the terminal is not recognised. Needs ImageMagick. | [FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#ascii--block-character-fallback) |
| **Placement calibration** | `:Image calibrate`: measuring once how far off this terminal places an image (`terminal_padding`, `cell_aspect`). | [FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#placement-calibration) |
| **Draw inset** | A margin of cells inside the frame that absorbs an offset smaller than one cell (`display.draw_inset`). | [architecture.md](architecture.md#placement-is-whole-cell-and-that-is-the-protocol) |

## Neovim

| Term | Meaning here | More |
| --- | --- | --- |
| **`nvim_ui_send`** | The API call that writes the image to the terminal. Without it nothing can be drawn, and `:checkhealth images` checks it first. | [health.md](health.md) |
| **Health check** | `:checkhealth images`: terminal, clipboard and screenshot tools, ImageMagick, OCR and more. | [health.md](health.md) |

## Tools and libraries

| Term | Meaning here | More |
| --- | --- | --- |
| **ImageMagick** (`magick`) | Optional for display, required for SVG, block graphics, redact, scale, optimise, convert and zoom (export too, without pdfport.nvim). | [architecture.md](architecture.md#where-imagemagick-is-a-requirement-rather-than-an-improvement) |
| **tesseract** | The OCR engine behind `:Image ocr`; language data is installed separately. | [FEATURES/CAPTURE.md](FEATURES/CAPTURE.md#ocr--read-the-text-out-of-an-image) |
| **pdfport.nvim** | Optional: `:Image export` then goes through it. | [pdfport.nvim](https://github.com/WKDSteve/pdfport.nvim) |
| **lib.nvim** | Shared base of the plugins of this family: command layer, notifications, file writes, progress. | [lib.nvim](https://github.com/WKDSteve/lib.nvim) |
| **ui.nvim** | Optional here: it draws the plugin's selection lists and image info window and shows its context menu entries; `:Image compare` does not run without it. | [ui.nvim](https://github.com/WKDSteve/ui.nvim) |
| **testing.nvim** | Test runner of this family; runs the specs headless. | [testing.nvim](https://github.com/WKDSteve/testing.nvim) |
