# pack.nvim

Startup time, the downloaded and local plugins and the updates available for `vim.pack`.

## Setup

```lua
require("pack").setup({
    -- Makes :Pack update and :Pack apply refuse, to not update by accident, or a function giving whether it does. Checking
    -- still works.
    disable_updates = false,
    -- Directories of plugins that are not downloaded: the ones of them on the runtimepath are listed as local.
    local_dirs = {},
    -- Of the window, or nil for 'winborder'.
    border = nil,
    -- A share of the editor width, columns when 1 or more, or nil to fit the content.
    width = 65,
    -- A share of the editor height, lines when 1 or more, or nil to fit the content.
    height = nil,
    -- Shown before each plugin by its type, coloured by its state, before each section title, and for updates and errors.
    icons = {
        downloaded = "\u{f1b2}",
        dependencies = "\u{f1b3}",
        locals = "\u{f07b}",
        startup = "\u{f0e7}",
        eager = "\u{f135}",
        deferred = "\u{f017}",
        update = "\u{f03d4}",
        updated = "\u{f00c}",
        error = "\u{f00d}",
    },
})
```

Call it early, as the startup time is measured from here.

## Commands

| Command | Function | Does |
|:---:|---|---|
| `:Pack` | `require("pack").open()` | The dashboard: the startup time, the downloaded and local plugins and, once fetched, the downloaded ones with updates. `q` or `<Esc>` closes it. |
| `:Pack dashboard` | `require("pack").open()` | The same. |
| `:Pack check [plugin ...]` | `require("pack").check(names)` | Fetches without checking out and returns pending updates (`from`, `to`, `behind`, `log`, `stat`) and `errors`. Prints JSON on stdout in `--headless` mode, or opens a summary float interactively. |
| `:Pack apply <name>=<sha> ...` | `require("pack").apply(targets)` | Updates offline via `vim.pack.update(..., { offline = true, force = true })` to the reviewed commits, which must be what the last check fetched, else refuses and says to check again. |
| `:Pack update [plugin ...]` | `require("pack").update(names)` | Opens (or reuses) the dashboard and updates out-of-date plugins, or the named ones, inline via `vim.pack.update(..., { force = true })`. |
| `:Pack skill` | - | Copies the skill for an agent to review and apply updates, or prints it with `--headless`. |
| `:Pack clean [plugin ...]` | `require("pack").clean(names)` | Runs `:packdel` for those plugins, or `:packdel ++all` for the inactive ones. |
| - | `require("pack").add_local(specs)` | Adds local plugins (paths or names resolved from `local_dirs`, plus `after/`) to the runtimepath, registers them under `Local`, and runs `config`. |
| - | `require("pack").defer_local(specs)` | Same as `add_local`, but defers running `config` until after `VimEnter`. |
| - | `require("pack").add_remote(specs, opts)` | Wraps `vim.pack.add()` (`load = true, confirm = false` by default). Supports `"owner/repo"` shorthand, `deps`, `dep = true`, `build` (`PackChanged` hook), and `config`. |
| - | `require("pack").defer_remote(specs, opts)` | Defers `add_remote(specs, opts)` until after `VimEnter`. |
| - | `require("pack").defer(fn)` | Schedules `fn` after `VimEnter` (or immediately if already entered). |
| - | `require("pack").flush()` | Runs any queued `defer` callbacks synchronously. |
| - | `require("pack").setup(opts)` | Defines `:Pack` and starts measuring the startup time. |

With `disable_updates`, `:Pack update`, `:Pack apply` and their functions error. Updates run unreviewed code, so they
can be limited to a deliberate step, like only headless, where `:Pack apply` takes only the commits that were reviewed.

Updates are found by fetching every plugin, asking `vim.pack.get()` what it would update to, and counting the commits
in between. The dashboard updates nothing.
