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
    -- A share of the editor width, columns when above 1, or nil to fit the content.
    width = 0.3,
    -- A share of the editor height, lines when above 1, or nil to fit the content.
    height = nil,
    -- Shown before each plugin (up to date, has updates, local / unchecked), its type and each section title.
    icons = {
        clean = "\u{f111}",
        dirty = "\u{f192}",
        empty = "\u{f10c}",
        downloaded = "\u{f1b2}",
        dependencies = "\u{f1b3}",
        locals = "\u{f07b}",
        startup = "\u{f0e7}",
        eager = "\u{f135}",
        deferred = "\u{f017}",
    },
})
```

Call it early, as the startup time is measured from here to `VimEnter` and `UIEnter`.

## Commands

| Command | Function | Does |
|:---:|---|---|
| `:Pack` | `require("pack").open()` | The dashboard: the startup time, the downloaded and local plugins and, once fetched, the downloaded ones with updates. `q` or `<Esc>` closes it. |
| `:Pack dashboard` | `require("pack").open()` | The same. |
| `:Pack check [plugin ...]` | `require("pack").check(names)` | Fetches without checking out and returns pending updates (`from`, `to`, `behind`, `log`, `stat`). Prints JSON on stdout in `--headless` mode, or opens a summary float interactively. |
| `:Pack apply <name>=<sha> ...` | `require("pack").apply(targets)` | Validates each commit hash exists locally, pins it in `nvim-pack-lock.json`, and updates offline via `vim.pack.update(..., { offline = true, force = true, target = "lockfile" })`. |
| `:Pack update [plugin ...]` | `require("pack").update(names)` | Opens (or reuses) the dashboard and updates out-of-date plugins, or the named ones, inline via `vim.pack.update(..., { force = true })`. |
| `:Pack skill` | - | Copies the skill for an agent to review and apply updates, or prints it with `--headless`. |
| `:Pack clean [plugin ...]` | `require("pack").clean(names)` | Runs `vim.pack.del()` for those plugins, or all inactive ones. |
| - | `require("pack").add_local(specs)` | Adds local plugins (paths or names resolved from `local_dirs`, plus `after/`) to the runtimepath, registers them under `Local`, and runs `config`. |
| - | `require("pack").defer_local(specs)` | Same as `add_local`, but defers running `config` until after `VimEnter`. |
| - | `require("pack").add_remote(specs, opts)` | Wraps `vim.pack.add()` (`load = true, confirm = false` by default). Supports `"owner/repo"` shorthand, `deps`, `dep = true`, `build` (`PackChanged` hook), and `config`. |
| - | `require("pack").defer_remote(specs, opts)` | Defers `add_remote(specs, opts)` until after `VimEnter`. |
| - | `require("pack").defer(fn)` | Schedules `fn` after `VimEnter` (or immediately if already entered). |
| - | `require("pack").flush()` | Runs any queued `defer` callbacks synchronously. |
| - | `require("pack").setup(opts)` | Defines `:Pack` and starts measuring the startup time. |

With `disable_updates`, `:Pack update`, `:Pack apply` and their functions error. Updates run unreviewed code, so they
can be limited to a deliberate step, like only headless, where `:Pack apply` pins commits that were reviewed first.

Updates are found by fetching every plugin and counting the commits it is behind the branch or tag it follows. Plugins
following a version range are not checked. The dashboard updates nothing.
