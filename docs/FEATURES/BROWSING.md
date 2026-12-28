# Browsing

Finding, stepping through and comparing images, whether the source is a
single buffer or a whole directory tree.

## List images in the buffer

Picks from every image link found in the buffer (or a visual range) and
shows the chosen one. Uses ui.nvim's UI kit picker when available, else
falls back to `vim.ui.select`.

- **Module:** `images/init.lua` (`M.list`), `images/scan.lua`
  (`M.buffer`)
- **Usercmds:** `:Image list`, `:'<,'>Image list` ([usercmds](../BINDINGS.md#user-commands))

## Gallery

Shows every image of the buffer (or a range) side by side in a grid, with
an automatically computed column count unless one is given explicitly.

Files in a terminal that draws pictures go straight on the screen, until the
cursor moves. With a picture from the net among them, or as block graphics, the
gallery is a window with [keys](../BINDINGS.md#gallery-window): `<CR>` loads
the picture from the net under the choice, or opens a picture large; `a` loads
all of them.

- **Module:** `images/init.lua` (`M.gallery`, `M.gallery_range`),
  `images/gallery.lua` (`M.layout`, `auto_columns`), `images/board.lua` (the
  window)
- **Usercmds:** `:Image gallery [cols]`, `:'<,'>Image` (range with no
  subcommand) ([usercmds](../BINDINGS.md#user-commands))
- **Keymaps:** `<leader>ig` ([keymaps](../BINDINGS.md#keymaps))
- **Config:** `opts.display.gallery_gap` (cells between tiles, default
  `1`)

## Next / previous

Jumps to the next or previous image link in the buffer and shows it; both
directions wrap around.

- **Module:** `images/init.lua` (`M.step`)
- **Usercmds:** `:Image next`, `:Image prev` ([usercmds](../BINDINGS.md#user-commands))
- **Keymaps:** `<leader>in`, `<leader>ip` ([keymaps](../BINDINGS.md#keymaps))

## Directory pickers

Browses images under `cfile`, `cwd`, or an explicit path, with a live
preview of the picture under the cursor. The list is opened through
`lib.nvim.pick`: the engine set in pickers.nvim answers (telescope, snacks,
its own), without pickers.nvim the picker of lib.nvim, which needs nothing
else. fzf-lua has no window a picture could be drawn into, so there snacks,
telescope or the picker of lib.nvim opens instead. `<Tab>` marks; confirming
several marked images shows them as a gallery instead of one image. The keys of
the engine for a split, a tab and the quickfix list take the file. The pictures from the net the current document links to
follow the files, by address (not for an explicit path).

- **Module:** `images/browse.lua` (`M.open`, `M.scan`, `M.scan_async`,
  `M.roots`, `M.engine`)
- **Usercmds:** `:Image pickers [cfile|cwd|path] [dir]` ([usercmds](../BINDINGS.md#user-commands))
- **Config:** `opts.display.browse_exclude` (directories skipped besides
  the always-excluded `.git`, default `{".deps", "node_modules"}`)

## Compare

Picks two images from a directory scan and shows them side by side (needs
ui.nvim). They're scaled proportionally to their true relative size, so a
small icon and a large photo don't render at the same size. The sizes come
from the file headers, else from ImageMagick. The document's pictures from the
net are offered as in the pickers; one is loaded once both are chosen.

- **Module:** `images/compare.lua` (`M.open`)
- **Usercmds:** `:Image compare [cfile|cwd|path] [dir]` ([usercmds](../BINDINGS.md#user-commands))

## Clear

Removes any displayed image, releases a pin, and closes a `:Image zen`
window, gallery window or hover float if one is open.

- **Module:** `images/init.lua` (`M.clear`)
- **Usercmds:** `:Image clear` ([usercmds](../BINDINGS.md#user-commands))
