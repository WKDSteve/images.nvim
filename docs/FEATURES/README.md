# images.nvim features

images.nvim shows images inside Neovim's terminal using the iTerm2 (OSC
1337) protocol instead of the Kitty graphics protocol, so it works on WezTerm
and native Windows. What that choice costs, and why the plugin's four
limitations share one cause, is in [architecture.md](../architecture.md).

Features are grouped by what they're for, not by source file:

- **[DISPLAY.md](DISPLAY.md)** — actually putting pixels on screen: the
  single-image path, hover, the ASCII fallback, remote images, the zen window,
  terminal capability detection.
- **[CAPTURE.md](CAPTURE.md)** — getting images onto disk and linked from a
  document, and turning one into another: paste, screenshot, replace, export,
  redact, scale, optimise, convert, OCR, orphan cleanup, image metadata.
- **[BROWSING.md](BROWSING.md)** — finding and comparing images across a buffer
  or a directory tree: list, gallery, next/prev, pickers, compare, clear.
- **[INTEGRATIONS.md](INTEGRATIONS.md)** — how images.nvim fits with lib.nvim,
  markdown.nvim, pickers.nvim, filetree.nvim, open.nvim, and pdfport.nvim.
