# TESTS/

The headless test suite for images.nvim. No plenary, no busted — a small
framework-free harness (`harness.lua`) whose specs are run by
[testing.nvim](https://github.com/WKDSteve/testing.nvim) (`.testing.lua`,
dialect `h`). See [docs/CONTRIBUTING.md](../docs/CONTRIBUTING.md) for the
workflow this fits into; this file is about what is actually covered.

## Running it

```sh
bash scripts/test.sh                  # every spec
bash scripts/test.sh --file config    # only spec files whose name contains "config"
bash scripts/test.sh --json ir.json   # also write the machine-readable result
```

Needs [`testing.nvim`](https://github.com/WKDSteve/testing.nvim),
and [`lib.nvim`](https://github.com/WKDSteve/lib.nvim) (a real dependency,
not a test-only one). Each is looked up in `$<NAME>_DIR`
(e.g. `$LIB_NVIM_DIR`), `.deps/<name>`, `../<name>` and
`stdpath("data")/lazy/<name>`, in that order; a missing one is a hard error.
`ui.nvim` and `gopath.nvim` are NOT required by the suite and not on its
runtimepath. `compare_spec.lua` needs `ui.kit` unreachable, `menu_spec.lua`
resolves ui.nvim on its own (a sibling checkout) and, without one, asserts
nothing (`assertions = "warn"` in `.testing.lua`). `gopath.nvim` is optional:
`resolve_spec.lua` appends it in its own editor when it is found (`$GOPATH_NVIM_DIR`,
`.deps/`, a sibling; CI checks it out) and otherwise prints an `n/a` line.

The specs run in discovery order (sorted by path), each file in an nvim of its own
(`isolated = "file"`); `cell_spec.lua` relies on that (see its header). The
calibration sandbox lives in `TESTS/minimal_init.lua`.

CI (`.github/workflows/ci.yml`) runs this, `stylua --check` and `luacheck`
on every push and PR to `main`, plus a separate job that generates the
module map.

## Test sheets

`TESTS/sheets/*.sheet.lua` are feature sheets of testing.nvim
([SHEETS.md](https://github.com/WKDSteve/testing.nvim/blob/main/docs/SHEETS.md)):
what a person would check by hand, written down as data and run in a child
editor with a UI attached. `TESTS/sheets_spec.lua` runs each as one case
(`sheet:<id>`); `TESTS/sheets/features.lua` is the catalog of functionalities
they name.

The sheets drive images.nvim in the **real own tree of filetree.nvim** (with the
menus and dialogs of ui.nvim): the badge on an image no document links, two
tabs on two projects, and the actions "look again" and "delete" from the
context menu, with the mouse and the keys a person uses. Both plugins are looked
up like a dependency (`$FILETREE_NVIM_DIR` / `$UI_NVIM_DIR`, `.deps/<name>`,
`../<name>`, the lazy.nvim directory) but stay off the runtimepath of the specs;
without them a sheet is a reported skip (`n/a`), which is red on CI, where the
workflow checks both out below `.deps/`.

```sh
bash scripts/test.sh --file sheets                 # all sheets (writes a missing snapshot)
testing sheets step images.tree-orphan-delete --run --format=text   # one sheet, step by step
testing sheets report . --from ir.json             # what is left for a person (judge, manual)
```

| Sheet | Checks |
| --- | --- |
| `images.tree-orphan-badge` | The badge on the unreferenced image, the counts on its folders, and that both go when a written document links the image |
| `images.tree-orphan-roots` | Two tabs on two projects: each tree shows the badges of its own root, a closed tab's project is forgotten |
| `images.tree-orphan-rescan` | "Look for unreferenced images again" from the menu of a folder, the line that says how many, the badge on a new image |
| `images.tree-orphan-delete` | "Delete this unreferenced image" from the menu: the tree's own question, No and Yes, the trash a folder; the line, the badge and the counts go |
| `images.tree-orphan-delete-program` | Which program the real trash backend starts for the image (`powershell`, `trash`, `gio` as recording stand-ins) |
| `images.tree-orphan-delete-system-trash` | A tree without a trash: the question of images.nvim, No and Yes, the image goes to the trash of the system |
| `images.orphans-while-typing` | `:Image orphans` while the user writes on: no key is lost to the list, a second call, `cancel`, and the last look before the image goes |
| `images.orphans-typed-ahead` | Keys typed while the editor looks for unused images answer neither the question in the tree nor the one of `:Image! orphans` |
| `images.tree-zen-open` | `<CR>` on an image with the tree's text preview open: the preview goes first, the zen float opens with no `magick` started, its picture sent once (not again for its own WinResized), `images.show` not used |

What stays for a person (the real recycle bin of the system, the look in the
real editor) is in the `judge` and `manual` lines of the sheets.

## What "covered" means here

A file with real branching logic gets a spec that asserts real behaviour —
not a `require()` smoke test. Three categories are deliberately excluded, and
being clear about which is which matters more than the count of spec
files:

1. **UI that needs a real live backend.** Anything that opens a floating
   window and actually draws into it needs a terminal speaking a graphics
   protocol (OSC 1337) or block-graphics rendering that a headless run cannot
   observe. Where a module's *state machine* (`is_open`/`close`) is separable
   from its *draw call*, the state machine gets a spec and the draw call
   stays untested, with a comment saying so — see `redact_spec.lua`,
   `ascii_spec.lua`, `zen_spec.lua`. Fully interactive flows with no
   pure remainder (`images.calibrate`'s nudge loop, `images.debug`'s
   measurement tools) have no spec at all; they are diagnostic/calibration
   tools, not commands with a testable contract.
2. **Pure `@types`/`---@meta` files.** `lua/images/@types/init.lua` has no
   runtime behaviour to assert against.
3. **Real external processes.** Subprocess/network calls that cannot be
   stubbed without losing the point of the test (e.g. an actual `magick`
   invocation's pixel output) are exercised only up to the seam — `vim.system`
   and `require()`d command wrappers are stubbed at `package.loaded` *before*
   the module under test is required, per the module's own convention (see
   `paste_target_spec.lua`, `screenshot_spec.lua`).

Everything else with real branching logic has an assertion-based spec.

## Coverage by module

| Module | Spec | Notes |
| --- | --- | --- |
| `anchor.lua` | `anchor_spec.lua` | Positioning arithmetic across every `position` value |
| `ascii.lua` | `ascii_spec.lua` | `is_open`/`close`/`available()` only — drawing needs ImageMagick + a real window |
| `blocks.lua` | `blocks_spec.lua` | Geometry, sampling, painting, highlight-group budget |
| `browse.lua` | `browse_spec.lua` | `walk`/`roots`/scope resolution |
| `browse.lua` | `browse_list_spec.lua` | `:Image pickers` in the real list of lib.nvim: the picture of the entry under the cursor, marks, nothing left after it; which engine is asked when the one that answers has no preview window |
| `calibrate.lua` | — | Fully interactive (nudge loop + floating window); no pure remainder to test |
| `calibration.lua` | `calibration_spec.lua` | Persistence, merge-not-discard, zero-is-a-value, config precedence, corrupt-file survival |
| `cell.lua` | `cell_spec.lua` | Effective aspect ratio: assumption vs. configured vs. invalid, and where `apply()` writes it |
| `compare.lua` | `compare_spec.lua` | The ui.nvim-availability guard only — `ui.kit.compare`'s UI stays untested. See "Bug fixed during this audit" below |
| `config/` | `config_spec.lua` | Defaults, merge, validation |
| `drawable.lua`, `convert.lua` | `svg_background_spec.lua` | An SVG is converted in the background wherever a picture is shown: once per file, checked before each start, late answers, nothing left of a conversion nobody waits for |
| `proc.lua` | `svg_embedded_spec.lua` | An ImageMagick that cannot read the pictures an SVG carries inside: the cause and what helps, wherever its error text is shown, and never the contents of the picture |
| `drawable.lua`, `convert.lua` | `shrink_background_spec.lua` | The same for a picture over `display.max_file_mb`: one queue with the SVGs, an SVG that is converted and then shrunk, and below the limit everything as before |
| `convert.lua` | `convert_spec.lua` | Format/resize/optimise argument building and callback wiring |
| `debug.lua` | — | Diagnostic/measurement tool; every function draws into a real window on purpose |
| `gallery.lua` | `gallery_spec.lua` | Grid layout arithmetic |
| `guard.lua` | `guard_spec.lua` | The shared capability guard's warn-once/reset state machine |
| `health.lua` | `health_output_spec.lua` (the first check), `health_names_spec.lua` (the commands it names; the rest manually) | Every "dependency missing" branch returns before calling further into that dependency — see below |
| `hover_float.lua` | `hover_float_spec.lua` | State/lifecycle only |
| `info.lua` | `info_spec.lua` | Metadata formatting |
| `init.lua` | (exercised via `keymaps_spec.lua`/`usrcmds_spec.lua`/`blocks_spec.lua`) | The command surface itself is thin wiring over already-tested modules |
| `integrations/menu.lua` | `menu_spec.lua` | `enable`/filetype gating, `submenu()`'s empty case — real `ui.contextmenu`, resolved locally (see the spec's header) |
| `integrations/picker.lua` | `picker_integration_spec.lua` | Item shaping |
| `ocr.lua` | `ocr_spec.lua` | Binary discovery, language parsing |
| `orphans.lua` | `orphans_spec.lua` | Orphan detection |
| `orphan_index.lua` | `orphans_encoding_spec.lua` | The name of an image in every encoding (UTF-8, UTF-16, Latin-1, composed and decomposed) and every form a character may be written in |
| `orphan_index.lua`, `ignored.lua` | `orphans_built_spec.lua` | `build`, `dist` and `target` are read when git does not ignore them, their images are never judged; what git is asked, how often, and an answer that is not clear |
| `orphan_index.lua` | `orphans_editions_spec.lua` | `icon@2x.png` is in use when `icon.png` beside it is |
| `orphan_index.lua` | `orphans_large_spec.lua` | Data over the size limit is searched in parts, any other text of that size ends the search; a document that grows, shrinks or goes during the search |
| `orphan_index.lua`, `integrations/tree.lua` | `orphans_linked_spec.lua` | A link to a folder that is not searched ends the search and is named; one to a folder of the project, a circle or nowhere does not |
| `orphan_index.lua` | `orphans_linked_file_spec.lua` | A linked document, text or drawing is read like the file |
| `ignored.lua` | `ignored_git_spec.lua` | The real git: no program named in the project's configuration is started |
| `orphan_index.lua` | `orphans_windows_spec.lua` | The spellings Windows has for one file: case, drive letter, short name, junction |
| `orphan_index.lua`, `orphans.lua` | `orphans_network_spec.lua` | A project on `//server/share` is refused with a message, and no link to another computer is looked up |
| `buffer_view.lua`, `zen.lua`, `scan.lua`, `paste.lua`, `orphan_index.lua`, `orphans.lua`, `integrations/tree.lua` | `linked_folder_spec.lua` | A folder that is reached by a link, as `/tmp` is on macOS: buffer names have the real one, everything else the one that was written |
| `orphan_index.lua` | `orphans_linked_docs_spec.lua` | A document behind a linked folder of the project: its links that go up start from the folder of the link too; links behind links, circles, the limit |
| `orphan_job.lua`, `orphans.lua`, `integrations/tree.lua` | `orphans_async_spec.lua` | The search in the background: one at a time, stopped, failed, a user who went on elsewhere, and a project that changes during the last look |
| `orphan_index.lua`, `integrations/tree.lua` | `orphan_tree_spec.lua` | Unreferenced images of a whole project (what counts, a partial walk names nothing, the scan in slices) and the decorator `orphan` at lib.nvim's tree registry: no scan before a tree subscribes, `get` with every way to the disk closed, rescans after a written document and a file operation, the roots the tree names (one scan per root, a root below another, the working directory as the fallback), and the two actions (delete through the trash of a tree or after a question of its own, judged again right before; look again) |
| the own tree of filetree.nvim | `tree_drive.lua` (a hand run, not in the suite) | `FILETREE_NVIM_DIR=<checkout> nvim --clean --headless -u NONE -l TESTS/tree_drive.lua`: the orphan badge in the real tree, the two actions picked from the menu (look again on a folder, delete through the tree's trash with No and Yes), and that `<Tab>`, `<CR>` and the menu entries "Image info" / "OCR" of an image node reach images.nvim with the node's path. filetree.nvim is no dependency, so its checkout never decides about this suite |
| `paste.lua` | `paste_target_spec.lua` | Filename sanitising and target-path resolution |
| `pdf.lua` | `pdf_spec.lua` | Page/DPI config reading |
| `pixels.lua` | `pixels_spec.lua` | Raw pixel sampling arithmetic |
| `ps_path.lua` | `ps_path_spec.lua` | A path in a PowerShell script stays inside its string (hostile quotes, real `powershell.exe` round trip) |
| `redact.lua` | `redact_spec.lua` | `is_open`/`close` only — box-marking is interactive |
| `remote.lua` | `remote_spec.lua`, `remote_download_spec.lua` | URL detection, private-host refusal (also for a cached picture), download argv; one download for two callers (also for an address twice in a list), stopping, exit, what of an address is shown |
| `remote.lua` | `remote_list_spec.lua` | Several pictures asked for together: four at a time, progress, stopping one or all, a download that cannot start, a receiver that raises |
| every view | `remote_rules_spec.lua` | Zen, gallery, compare and picker keep the rules of `:Image show`: the switch, private hosts, limits, the question about an SVG |
| every view | `remote_no_request_spec.lua`, `remote_no_local_file_spec.lua` | Listing, previews and paging start no download and look up no host, counted at the process; commands that need a file refuse an address |
| `board.lua` | `board_spec.lua` | The gallery window: choosing, loading, stopping, late answers, another size, zen and back, block graphics |
| every view | `block_choice_spec.lua` | A real picture, block graphics or neither: what gallery and zen choose, the gallery's grid and title as blocks; redact and compare never use blocks |
| `board.lua`, `zen.lua` | `view_lifetime_spec.lua` | The gallery window and zen beside what else happens: another buffer in their window while a picture loads, a passing `:Image show` just before |
| `canvas.lua` | `canvas_spec.lua` | Block graphics in a box: latest wins, the old picture stays, two processes at a time |
| `browse.lua`, `compare.lua` | `browse_remote_spec.lua`, `compare_remote_spec.lua` | Pictures from the net in the list, the preview and the panes; both compared pictures stay on screen; one that failed is loaded again |
| `share.lua` | `share_spec.lua` | Windows, played on every system without looking at a disk: a link to another computer is looked up by no list and no resolver, a command for the picture under the cursor asks once (yes, no, Esc, nobody there), the own computers and typed paths are not asked about |
| `scan.lua` | `scan_network_spec.lua` | A list of pictures looks up no `//server/a.png`, the search for unused images neither that nor an address, and it sends no request |
| `zen.lua` | `zen_shape_spec.lua` | The size of an SVG is asked in the background: the window waits, takes the shape, and a late answer is for no other picture |
| `zen.lua` | `zen_blocks_spec.lua`, `zen_remote_spec.lua` | Block graphics in the window; placeholder, loading, paging, late answers |
| `resolve.lua` | `resolve_spec.lua` | Link scanning, extension checks, path resolution, the `vim.fn.expand` shell-injection regression |
| `scale.lua` | `scale_spec.lua` | Fit/compute arithmetic, and `draw_box` (the box `anchor` draws in: inset, fit, centring) |
| `scan.lua` | `scan_spec.lua` | Buffer scanning, line-range restriction, found/missing split |
| `screenshot.lua` | `screenshot_spec.lua` | Availability detection |
| `terminal.lua` | `terminal_draw_spec.lua`, `osc1337_sequence_spec.lua`, `pty_osc1337_spec.lua`, `capability_spec.lua` | Draw-call shaping, the OSC 1337 bytes (also read back from a real tmux terminal via `testing.pty`; n/a without tmux) and terminal-capability detection |
| `source.lua` | `source_spec.lua` | Formats by their first bytes, the prefix in every argument list that only shows a picture; the second half with the real ImageMagick |
| `svg.lua` | `svg_spec.lua` | Which references count as outside, what cannot be read; what is started by itself and what is asked, with a stand-in ImageMagick and then the real one |
| `svg.lua` | `svg_write_spec.lua` | The same rule for the commands that write a file: every command by cursor, by path and typed, sets, pdfport, `images.convert` itself, the keys of the zen window; stand-in and real ImageMagick |
| `testcard.lua` | `testcard_spec.lua` | Generated PNG correctness |
| `viewport.lua` | `viewport_spec.lua` | Zoom around a fixed point, the zoom floor and ceiling, pan/drag clamping, the picture box (inset + letterbox) a cell is measured against, cell selection → source rectangle |
| `.testing.lua` | `testing_config_spec.lua` | Every guard of the runner stays at `"error"` (a loosened guard would let a deprecated API through unnoticed) |
| the whole source | `uri_names_spec.lua` | No call of a `vim.uri_*()` function, which Neovim 0.13 deprecated |
| `win_clipboard_worker.lua` | `win_clipboard_worker_spec.lua` | Request queueing/serialization, response parsing, timeout + respawn, shutdown — `vim.system` stubbed, the real Windows-only PowerShell process is out of reach headlessly (see this file's own header) |
| `zen.lua` | `zen_spec.lua`, `zen_viewport_spec.lua`, `zen_save_dir_spec.lua` (`save.dir` names a folder literally, `~` and variables aside), `zen_save_spec.lua` (`gs`/`gy`: the visible rectangle from the original, also at a selection's offset; file name, `-2` instead of overwriting, `save.dir`, `save.ask`; the whole original not saved, a PNG original copied as it is; the `gy` cache; nothing without magick), `zen_select_spec.lua` (mouse and keyboard selection, cut from the original at the right offset also when nested, the stack: parent hidden, `<BS>` back and redrawn, `q` closes all; a click cuts nothing, a zoom drops the selection, a press beside the picture is handed back), `zen_mouse_spec.lua` (zoom around the point under the pointer, centre when off the picture, drag measured from its start, derived drag/release keys, a wheel aimed elsewhere does nothing), `zen_legend_spec.lua` (title factor, footer, narrow footer, `legend = false`, every frame change followed by a draw, the `?` list from the registry, nothing drawn over it) | State/lifecycle; zoom/pan with a real PNG and a stubbed crop — latest-wins (no second `magick` while one runs, the rectangle reached by then is cut next), the crop cache, keys bound through the registry, the no-ImageMagick and unknown-size refusals |
| `bindings/autocmds.lua` | — | One autocmd registration, no branching |
| `bindings/keymaps.lua` | `keymaps_spec.lua` | Filetype gating, buffer-local registration |
| `bindings/usrcmds.lua` | `usrcmds_spec.lua`, `usrcmds_help_spec.lua`, `complete_literal_spec.lua` | Subcommand routing and completion, names taken literally; every flag and `key=value` has an option-float text |

## The four checks this pass looked for specifically

(Found across a wider cross-repo campaign; each checked here on its own
merits, not assumed absent.)

- **A "dependency missing" branch that still calls into that dependency.**
  Read through by hand: `health.lua`'s eleven checks each `return` (or fall
  through a branch that does not touch the missing thing) as soon as a
  prerequisite is absent — `check_pdf`, `check_ocr` and `check_clipboard` in
  particular each have three-way branches (off / dependency missing / tool
  missing) that return at every non-final step. Not found here.
- **A non-idempotent augroup.** Every `autocmd.group(name, ...)` call in this
  codebase passes `clear = true` (`ascii.lua`, `bindings/autocmds.lua`,
  `hover_float.lua`, `redact.lua`, `integrations/picker.lua`, `zen.lua`,
  `init.lua`'s `arm_clear`) — checked against `lib.nvim`'s own
  `autocmd.group()`, which re-clears on a cache hit too when asked. Not
  found here.
- **Byte/display-column/char-index confusion.** `resolve.under_cursor`
  compares `nvim_win_get_cursor`'s column against `line:find`-derived ranges
  — both are byte offsets in Lua string operations, consistently. Not found
  here.
- **Windows path bugs.** `resolve.to_path` normalises `\` to `/` explicitly
  (with the reasoning for why in its own comment) and `M.to_path`'s remote-URL
  check requires literal `://`, which a `C:\` drive path never produces.
  Verified empirically on this machine (Windows 11), not just by inspection.

## Bug fixed during this audit

`images.compare`'s `M.open` called `require("ui.kit").compare(...)` directly,
with no `pcall`. docs/installation.md documents ui.nvim as optional
everywhere else ("falls back to `vim.ui.select`"), and every other
ui.kit-backed path in this plugin (`images.init`'s `kit()`, `images.browse`'s
`open_select`) resolves it with `pcall` and degrades cleanly. `:Image
compare` was the one path that did not: without ui.nvim installed, running it
with two or more images raised an uncaught `module 'ui.kit' not found`
error instead. Fixed to `pcall` the require and report a clear message
instead (there is no `vim.ui.select` equivalent for a two-image
SEARCH->MARKED->COMPARE flow, so unlike `:Image list` this command still
needs ui.nvim — it just says so now instead of crashing).
`compare_spec.lua` pins the fix: confirmed failing against the pre-fix code
before being added, per usual regression-test practice.

## The data of the machine

`minimal_init.lua` loads `isolate.lua`: a spec sees none of the variables that name data, git has none of its
pointers and reads no global or system config, the home folder is an empty one on Windows, and `stdpath()` points
into a throwaway folder outside a child editor of testing.nvim. `isolation_spec.lua` proves it with a decoy folder.
