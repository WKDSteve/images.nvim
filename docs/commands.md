# Command reference

images.nvim registers exactly **one** user command — `:Image <subcommand>` —
built with [`lib.nvim.bindings.usercmd.composer`](https://github.com/WKDSteve/lib.nvim),
so dispatch, `<Tab>` completion and the cheatsheet all come from the same spec
and cannot drift apart. The name follows the `command` option.

For the one-line-per-route cheatsheet, see
[`BINDINGS.md`](BINDINGS.md#user-commands). This page carries the usage, the
arguments and the reasoning.

## Table of contents

- [Two things to know first](#two-things-to-know-first)
- [Showing](#showing)
- [Capturing](#capturing)
- [Converting](#converting)
- [Browsing and comparing](#browsing-and-comparing)
- [Diagnostics](#diagnostics)

## Two things to know first

**The range sits on the verb, not on a route.** `range = true` is declared once
for the whole spec, because the composer only honours the first `range` value
it finds — a mix would be misleading. Five routes read it: the bare `:Image`
becomes a gallery of the selected lines, `:'<,'>Image gallery` scopes the grid,
`:'<,'>Image list` filters the picker, `:'<,'>Image paste` takes the selected
text as alt text, and `:'<,'>Image export` makes one PDF of the linked images.
Everything else ignores a range.

**Most routes take an optional path, and default to the cursor.** Without an
argument, `show`, `info`, `replace`, `export`, `redact`, `ocr`, `scale`,
`optimise`, `convert`, `zen` and `draw` all act on the image link under the
cursor. Resolution order is: a Markdown link, a `<figure>`/`<figcaption>` block
(with markdown.nvim installed), [gopath.nvim](https://github.com/WKDSteve/gopath.nvim)'s
cursor resolver, then Vim's own `<cfile>`.

## Showing

### `:Image` · `:Image show [path]`

Show the image under the cursor, or `path`. With
`display.remote.enabled = true`, `path` may be an `http(s)` URL.

An SVG that refers to other files is shown after a question; with `path` typed there is none
([why](troubleshooting.md#an-svg-is-not-shown-by-itself)).

```vim
:Image                     " the link under the cursor
:Image show ./diagram.png
:'<,'>Image                " gallery of just the selected lines
```

Bare `:Image` with a range is a gallery, not a single image — the most common
case needs no subcommand either way.

### `:Image gallery [cols]` · `:'<,'>Image gallery [cols]`

Every image of the buffer (or the selection) side by side in a grid. The column
count follows from the number of images (as square as possible, at most 4)
unless you give one. With pictures
from the net among them, or in a terminal without pictures, it is a window: `<CR>`
loads or enlarges the chosen one, `a` loads all — see [BINDINGS → Gallery window](BINDINGS.md#gallery-window).
With block graphics the title of the window says so, and why.

- **Config:** `display.gallery_gap`.

### `:Image list` · `:'<,'>Image list`

Pick from every image link in the buffer (or the selection) and show the one
you choose. Uses ui.nvim's UI kit picker when available, else
`vim.ui.select`. A single local image is shown directly.

### `:Image next` · `:Image prev`

Jump to the next/previous image link and show it. Both wrap around. The keymaps
take a count: `3<leader>in` lands three images on and wraps exactly as one step
would.

### `:Image zen [path]`

One image large (90 % x 85 % of the editor by default), in a **real editable window** rather than an overlay —
which is what lets it survive a hover popup opened alongside it. Redraws on
`WinResized`/`VimResized`, clears on `WinClosed`.

Inside it, `+`/`-` zoom into the picture, `hjkl` move the visible part, `0`
shows the whole picture again, `<S-Up>`/`<S-Down>` resize the window — see
[BINDINGS → Zen window](BINDINGS.md#zen-window). Zoom needs ImageMagick.
`n`/`p` turn to the document's next/previous picture; `path` may be an
`http(s)` URL, as for `show`. Where block graphics stand in for the picture,
they are drawn into this window and its keys work as usual.

- **Config:** `display.zen.width` / `display.zen.height`, `display.zen.sizes`,
  `display.zen.keys`.

### `:Image draw <position> [path]`

Draw at a named anchor in the current window: `full`, or one of the nine
corner/edge/center anchors from `images.scale.POSITIONS`. This is the
positioned single-shot primitive that `zen`, the hover float, `redact` and the
picker preview all delegate to internally.

```vim
:Image draw full
:Image draw top-right ./logo.png
```

Also available as Lua, and that is the form another plugin should use:

```lua
require("images").draw(target, position, path, opts)
```

`target` is a window handle, a buffer handle (resolved to whichever window
currently shows it), or `nil` for the current window. Pass `opts.defer = true`
when you opened the window in the same tick as the call — see
[architecture.md](architecture.md#what-it-takes-to-draw-reliably) for why that
matters.

### `:Image pin` · `:Image clear`

`pin` keeps the current image on screen instead of clearing it on the next
`display.clear_events` trigger; a second `pin` releases it. `clear` removes
displayed images, releases a pin, and closes a `:Image zen` window, a gallery
window or a hover float if one is open.

## Capturing

### `:Image[!] paste [env|abs|rel|repos] [name] [path=<mode>|<prefix>]`

The everyday case for documentation: take a screenshot, run it, and the PNG is
written to `assets/<document>-<timestamp>.png` with `![](assets/…)` inserted at
the cursor. If a `Resources` or `Ressourcen` folder already exists next to the
document, that one is reused instead of creating `assets` alongside it
(`paste.existing_dir_names`). No image on the clipboard leaves no folder behind
either way.

Afterwards the cursor sits inside the link's empty alt text (`![|](assets/…)`)
in insert mode, ready to type the caption — not behind the link, where nothing
is left to write. A link that already has alt text puts it into the path
instead. `paste.link_cursor` tunes or disables this.

Image and link go to the document and the place the paste was asked for, also
when another window was entered while a prompt was open or the image was read.
When that line is gone by then, the image is saved, and a message says where.

When more than one level of the target directory is missing, you are asked
before it is created (`paste.confirm_create_dir`, see
[configuration.md](configuration.md#paste)).

`:Image paste {name}` uses `{name}` as the filename directly, skipping any
prompt. The name is the rest of the line, so `:Image paste my shot` saves
`my shot.png`; like every name you give, it means that file. When that file is there already, you are asked before it
is replaced (default: No, nothing is written and no link is inserted), also for a name typed into the prompt;
`:Image! paste {name}` replaces it without asking. A count on `<leader>iv` forces the prompt instead — see
[configuration.md](configuration.md#paste).

The mode can be given as a bare first word — `:Image paste env`, `:Image paste abs`,
`:Image paste rel`, `:Image paste repos` — with the file name after it
(`:Image paste env shot`); a first word that is not one of these is the file
name, as before. `path=...` (which wins when both are given) picks how the
inserted *link* spells out the image's location —
never where the file itself is written, only the link text. A space in the path
is written `%20` (`![](assets/my%20notes-1.png)`), since a bare one ends the
target of a Markdown link; a template that takes no URL (`![[%s]]`) gets the path
as it is.

- `path=relative` (default) — relative to the document, unchanged from before this argument existed
- `path=absolute` — the full filesystem path (short word: `abs`)
- `path=env` — rooted at an environment variable when the file sits under a
  known root — `$NVIM_CONFIG_DIR/…`, `$REPOS_DIR/…`, one of your
  `paste.env_roots` or any other root of lib.nvim's `fs.roots` registry — and the relative path otherwise. With gopath.nvim
  installed this is exactly what `:Gopath to-nvim-dir` / `to-repos-dir` would
  produce. Combine it with `paste.default_path_mode = "env"` to make it the
  default.
- `path=repos` — rooted at `$REPOS_DIR` (falls back to `relative` outside it, errors if `$REPOS_DIR` is unset)
- `path=<anything else>` — a literal custom prefix, e.g. `path=/static/img`

Without `path=...`, `paste.default_path_mode` decides (default `"relative"`,
so a plain paste stays a one-keypress action); set it to `false` to be asked
interactively every time instead — see
[configuration.md](configuration.md#pastedefault_path_mode--image-paste-path).

### `:Image screenshot`

The same thing in one step: it takes the screenshot itself rather than reading
whatever is already on the clipboard, then continues like `paste`, except that
the link is always written relative to the document (`paste.default_path_mode`
is not read).
Uses `screencapture -i` on macOS, `grim`+`slurp` or `maim -s` on Linux, and the
Windows Snipping Tool (`ms-screenclip:`) on Windows.

Windows is the least certain of the three: there is no documented way to have
the Snipping Tool write directly to a file, so this path waits for a new image
to appear on the clipboard, with a timeout
(`display.screenshot.windows_timeout_ms`, default 60 s). `:Image paste` remains
the proven two-step fallback.

### `:Image replace [path]`

Overwrite an existing image file with the clipboard image, keeping the link
that already points at it. The file keeps its format: for anything but a PNG the
clipboard image is converted first, which needs ImageMagick (transparent areas
become white in a JPEG or BMP). Without it, for an SVG, and when the conversion
fails, the command says so and the old file stays as it was.

### `:Image redact [path]`

Censor mode in a zen window: zoom, pan and `?` work as there, a selection
marks a box instead of opening a part, and `gs`/`gy`/`<BS>` are not bound
(they would hand out the picture with the boxes not burned in yet). The `?`
list does not show `w` and `u`, which belong to redact.

| Key | Does |
| --- | --- |
| left-button drag, or `v` then hjkl/HJKL, `<CR>` | mark a box (shown black right away) |
| `u` (`3u`) | remove the last box, or three, clamped to what is there |
| `w` | burn every box in and write `photo.png` → `photo.redacted.png` |

The source file is never touched. Selection happens entirely in terminal cells
— a terminal has no pixel-precise mouse input at all — so each box is padded by
`display.redact.padding_cells` (default one cell of the view it was marked in): over-redacting is the safe
failure mode, under-redacting is not. Needs ImageMagick. Full rationale in
[FEATURES/CAPTURE.md](FEATURES/CAPTURE.md#why-boxes-are-padded-generously).

### `:Image orphans` / `:Image! orphans`

Find image files directly in the `paste.dir` folder next to the current document
that no document of the project links anymore, and offer to move them to the
trash one at a time. Images in a `Resources` folder
(`paste.existing_dir_names`) are not offered. Worth running before a commit that
touched a lot of images, not on every save.

- **The project** is the repository the document lies in (`.git`, `.hg`, `.svn`,
  `.jj` or an Obsidian vault; the outermost one when they are nested), otherwise
  the working directory when it holds the document, otherwise the document's
  own folder. The list names the folder that was searched.
- **Asked** are all Markdown and HTML files below it, documents with unsaved
  changes and the open buffer, and **every other file that is text**, whatever
  its extension and without one (`Makefile`, `.canvas`, `.csv`, `.log`). Not opened are
  archives, fonts, audio, video, PDF and office files, programs; a file whose first
  8 KiB are full of zero and control bytes is no text (UTF-16 is). Folders of
  version control and tools (`.git`, `.cache`, `.venv`, …) are not entered.
- **`build`, `dist` and `target`** are read when git does not ignore them, and skipped when it does or the project is no git
  repository. Images in there are never offered. `node_modules` is always skipped; when git does not ignore
  it nothing is offered, and the message names it. Git is asked once in a search for all of them,
  and once more in each submodule that has one. When it gives no clear answer
  nothing is offered either.
- **A linked folder** (symbolic link, junction) is not followed. When it leads out of the project or into a folder that is not
  entered, documents behind it may use an image: nothing is offered, and the message names the link and its target. One that
  leads to a folder of the project is no obstacle: a link in a document there that goes up (`../assets/a.png`) counts from
  the folder of the document and from that of every link that leads to it (with more than 64 of them nothing is offered).
  Neither is a link inside of a folder that is not entered, one named `build` or `node_modules` that git ignores, or one that leads nowhere. A
  linked file is read like any other.
- **The file name anywhere in the text is enough**, as it is or encoded
  (`my%20pic.png`), in any case: in a link, an `import`, a component, a shortcode, a
  MyST block, a web address, a sentence. So is `pic.*`, and as the argument of a TeX
  command the name without its extension (`\includegraphics{plot}`), in `.tex` files
  that name anywhere.
- **One thing does not count:** a link in Markdown or HTML (`[](…)`, `[label]: …`, `src`,
  `href`, `poster`, `data`, a relative `import` or `require`) that leads to **another
  file of the same name**, which exists. In `.mdx`, `.qmd` and `.rmd` even that one counts.
- **`icon@2x.png` is in use when `icon.png` is**, in the same folder and with the same extension (also `@3x`, `@1.5x`):
  whatever shows the one takes the other by itself.
- **In every encoding and form:** UTF-8, UTF-16 with or without a mark at its beginning, Latin-1, accents composed or
  decomposed (macOS), `%28`, `\u0028`, `&#40;`, `\/`. In a text that is no UTF-8 a name with characters outside ASCII
  counts as soon as the rest of it fits.
- **Data over 16 MiB** (`.log`, `.csv`, `.tsv`, `.sql`, `.txt`, `.json`, `.jsonl`, `.ndjson`, `.geojson`) is searched in parts and never read as
  a whole. With a document, a script or any other text of that size nothing is offered, and the message names it.
- **A document that another one includes** (`{{< include part.md >}}`, `--8<-- "part.md"`) is searched for
  names too, its links start from the other folder.
- **In doubt an image is in use.** A name that is put together when the page is built
  (`${name}-dark.png`, `import.meta.glob("./*.png")`; in scripts and code also `$name.png` and `%name%.png`) counts for
  every image it may be. A link that leads to no file counts for every
  image of that name, and `/assets/a.png` for every `…/assets/a.png`: the top of the site may be
  `public` or `static`. When a folder or a file cannot be read or
  disappears during the search, or the project
  has more than 50,000 entries, nothing is offered and the message says why.
- **Network paths** (`//server/share`) are not supported: nothing is searched, and the message says so. A link to one, or
  to `//cdn.example.org/a.png`, is never looked up; the name of the file in it counts like any other.
- **`:Image orphans` moves to the trash** of the system, after a question (default: No). When there
  is no trash or it fails, the file stays where it is and the message says so; nothing is ever
  deleted for good instead. The message names the reason and `:Image! orphans`, or tells you to search again when
  the file is not the one that was listed any more.
- **Windows deletes for good where a drive has no Recycle Bin**, and calls it a success. A lib.nvim with
  `fs.trash.recycle_bin` notices and leaves the file. With an older one no trash is offered for a network drive and for
  a drive without the folder of a Recycle Bin (some USB sticks), in WSL for every drive of Windows; a bin that is
  switched off or smaller than the image is not noticed then.
- **`:Image! orphans` deletes for good**, after a question of its own (default: No). Without a user
  interface (`--headless`) it refuses.
- **The search runs in the background**, the editor goes on. One that takes a moment says so;
  **`:Image orphans cancel`** stops it, and then nothing is offered or moved. There is one search at a time,
  calling again meanwhile starts no second one.
- **The list opens only for somebody who still waits for it**: in the same window and text, with the cursor where it
  was. Otherwise a message says how many images were found, and `:Image orphans` in that document shows
  them within five minutes.
- **Keys typed ahead answer nothing.** What is typed and not used yet is dropped before the list and before the
  question, and for half a second the question does not take the letters of its buttons.
- **Right before, the image is judged once more**, in the background too. That counts only when no file and no
  open document changed while the project was read (after three tries it is given up and the image stays), and it
  must be the file that was listed (size and time), which is checked at the very moment it goes.

## Converting

All four write a **new file** next to the source; the source is never edited in
place. The reasoning, and why a geometry is validated before ImageMagick sees
it, is in
[FEATURES/CAPTURE.md](FEATURES/CAPTURE.md#scale-optimise-convert--image-operations-as-file-operations).

Where the new file is there already, `scale`, `optimise`, `convert` and `export` ask before they replace
it (default: No); without a UI nothing is written. `:Image! scale …` (and likewise for the others) replaces it unasked;
in Lua that is `overwrite = true` in the options.

### `:Image scale <size> [path]`

Resized copy, `photo.png` → `photo.scaled.png`. `size` is `50%`, `800x600`,
`800x`, `x600` or `800x600!` (the `!` ignores the aspect ratio). Needs
ImageMagick.

### `:Image optimise [path] [--quality=<n>]`

Smaller copy, `photo.png` → `photo.optimised.png`: metadata stripped, best
compression. A result that is **not** smaller is deleted and reported with both
sizes — handing you a larger file and calling it success would be a lie. Needs
ImageMagick.

### `:Image convert <format> [path]`

Copy in another format, same stem, `<Tab>`-completed from `extensions`.
`:Image convert pdf` takes the same route as `:Image export`. The image formats
need ImageMagick.

A drawing that names other files, and a file ImageMagick would have to guess about, is read by `scale`, `optimise`,
`convert` and `export` only after a question; with `path` typed there is none
([why](troubleshooting.md#an-svg-is-not-shown-by-itself)).

### `:Image export [path]`

Export as PDF next to the source. Routes through
[pdfport.nvim](https://github.com/WKDSteve/pdfport.nvim)'s `create()` API
when that plugin is installed — asynchronous, lossless via `img2pdf` if
available. Without it, the ImageMagick-only path, also asynchronous.

A PDF of that name that is there already is replaced only after a yes (default: No; nothing without a UI);
`:Image! export` or `--yes` replaces it unasked.

### `:'<,'>Image export [--out=<pdf>] [--yes]`

`--out` has to end in `.pdf`, any other name is refused. An `--out` that exists is only replaced after a yes (`--yes`
skips the question).

With a range, every local image linked in those lines becomes **one multi-page
PDF**, the pages in the order of the links. The target is `--out`, or
`<first stem>-<N>pages.pdf` next to the first image; if that file is there, it is
asked about like `--out` (nothing without a UI; `!` or `--yes` replaces it unasked). Same routes as above (`pdfport.create` with
the whole list, else `magick a.png b.png out.pdf`). Links that do not resolve are
reported and skipped; remote URLs are not exported (download them first).

### `:Image export <dir|glob> [--out=<pdf>] [--yes]`

A directory or a glob (`shots/*.png`, `shots/**/*.jpg`) makes **one multi-page PDF** of every image in it. Only
files with an extension from `extensions` count; the pages are in natural order (`page2` before `page10`, case
ignored). Nothing matching is a message, not an empty PDF. Above `export.confirm_over` files (default 50; `0` =
never ask) it asks first, `--yes` skips the question. The target is `--out`, or next to the first image like the
ranged export. A single existing file is always exported alone, even with `[` in its name.

The part of the path that exists by that very name is taken literally (`[2024] photos/*.png`), only the rest is a
pattern: `*`, `?`, `[abc]`, `{a,b}` (up to 256 combinations) and `**` for any depth. A folder or image really
called `$NAME` comes before the value of the variable.

### `:Image ocr [path] [--lang=<code>] [--upscale[=N]]`

Run the image through `tesseract` and open the recognised text in a `markdown`
scratch split below. A screenshot of an error message becomes something you can
search, yank, correct and translate. The buffer is named after the source image
and reused, so running OCR on the same file twice replaces the previous result
instead of stacking windows.

```vim
:Image ocr
:Image ocr --lang=deu+eng
:Image ocr -l deu ./scan.png
:Image ocr --upscale ./small.png
:Image ocr --upscale=3 ./small.png
```

`--lang` / `-l` overrides `ocr.lang` for this run. `--upscale` enlarges the image with ImageMagick first (bare: 2x, `=N`: factor N) for this run, like `ocr.upscale`. Needs `tesseract` **plus**
the language data for whatever language is asked for — those install
separately. See
[FEATURES/CAPTURE.md](FEATURES/CAPTURE.md#ocr--read-the-text-out-of-an-image),
including why a Windows install is often present but not on PATH.

### `:Image info [path]`

Format, pixel dimensions and file size. The format name needs ImageMagick;
without it, size and dimensions (read from the file's header) are still shown.
ImageMagick is asked in the background. If you have gone to another window or
buffer, or started typing, by the time it answers, the lines are shown as a
message instead of opening a window.

## Browsing and comparing

### `:Image pickers [cfile|cwd|path] [dir]`

Browse every image under `cfile` (the folder of the current buffer's file),
`cwd`, or an explicit `dir`, with a live image preview per entry. The list is
the one of the engine you set in
[pickers.nvim](https://github.com/WKDSteve/pickers.nvim) (telescope, snacks or
its own), and the picker of lib.nvim without it; fzf-lua has no window for a
picture, so another engine opens there. `<Tab>` marks, and confirming more than
one shows them as a gallery instead of opening the first. The engine's keys for
a split or a tab open the file itself. Pictures from the net the
current document links to are listed by address; `<CR>` loads one.

While the file helper lists (see **Speed**), Neovim goes on. If you have gone to
another window or buffer, or started typing, by the time the list is there, a
message says how many images were found instead of opening the picker.

- **Config:** `display.browse_exclude`, `display.browse_max_entries`.
- **Speed:** with the file helper of filetree.nvim installed (`lib.nvim.fs.fast`) the folder is listed in
  another process: the tasks vault (6 300 images) in 52 ms instead of 131 ms; without it the plugin walks
  the folders itself as before.

### `:Image compare [cfile|cwd|path] [dir]`

Pick two images from the same kind of scan and view them side by side (needs
ui.nvim). Pictures from the net that the current document links are offered too
(not for an explicit path) and loaded once both are chosen. The two are scaled
to their **true relative size** (read from the file headers, else by
ImageMagick), which is the point: shown at equal size, two exports would hide
that one came out at twice the pixel dimensions of the other.

A picture from the net that could not be loaded says why in its pane; `<CR>`
tries again — see [BINDINGS → Compare window](BINDINGS.md#compare-window).

## Diagnostics

### `:Image check`

Re-run the terminal detection and report its result: the cached capability is
dropped and the same environment variables are read again, so a changed
`display.assume_supported` takes effect. The report says what decided — the
environment, the terminal's own XTVERSION reply, or the override — and warns
when the environment and the reply name different terminals. If the startup
query went unanswered it is sent again; the reply arrives asynchronously, so
a second `:Image check` reports it. OSC 1337 itself has no capability query, so
whether images really get through only shows when one is drawn.

### `:Image selftest`

`:Image check` followed by a drawn test card: the detection is re-run and
reported, and a generated card is shown. Whether the card is visible, sharp and
uncropped is your call; the command only puts both in front of you. On a
terminal that is not capable nothing is drawn and the reason is printed.

### `:Image calibrate`

Measure how this terminal actually places an image, interactively. It draws a
generated test card that exactly fills a framed window; `hjkl`/arrows nudge it
one cell per press, `+`/`-` adjust `display.cell_aspect` in 0.01 steps, `r`
resets, `<CR>` accepts, `q` cancels. The result is offered for saving under
`stdpath("data")` and applies on every start.

Run it once per terminal setup, not per project — and again on a different
machine, even one running the same synced config. See
[FEATURES/DISPLAY.md](FEATURES/DISPLAY.md#placement-calibration) for how the
tool works and
[architecture.md](architecture.md#placement-is-whole-cell-and-that-is-the-protocol)
for why it has to exist.

### `:Image debug <mode> [path]`

Measure image placement when something lands in the wrong spot, rather than
guessing at it.

| Mode | Answers |
| --- | --- |
| `report` | which coordinates were actually sent, per draw |
| `columns` | is this a constant offset (`terminal_padding` can absorb it) or a scaling one (it cannot) |
| `float` | is the window where Neovim claims it is |
| `disarm` | undo `report`'s instrumentation |

The failure modes these three were built to tell apart turned up two real bugs.

`report` is the one mode that leaves something behind between calls: it wraps
`images.terminal.draw` to log every draw, and the wrapper stays in place
until `:Image debug disarm` removes it again. Nothing else here changes
anything after it returns.
