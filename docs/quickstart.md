# Quickstart

Open a markdown file, put the cursor on an image link and press `<leader>im`
(or double-click the link, or run `:Image`). That is the whole first step.

Then, if nothing appears, the two checks answer why:

```vim
:checkhealth images        " terminal, clipboard tool and dependencies
:Image check                " re-run the terminal detection (environment variables, XTVERSION)
```

And the command that earns its place fastest:

```vim
:Image paste                " clipboard screenshot -> a file next to the document, link written
```

See [health.md](health.md) for what each line of `:checkhealth` means, and
[what-you-get.md](what-you-get.md) for the rest of the day-one command table.
