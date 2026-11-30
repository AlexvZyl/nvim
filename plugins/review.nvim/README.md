# review.nvim

Review the current branch against a base ref, in place.

## Setup

```lua
require("review").setup({
    base = "dev",
    width = 60, -- Or below 1 as a ratio of the editor's width, like 0.25.
    depth = 2,
    sign_priority = 6,
    view = "since_review", -- Or "all" for every change against the base.
    signs = { committed = "│", uncommitted = "╎" },
    -- Pull request threads, new and off by default.
    forge = {
        enabled = false,
        integration = "mock", -- Or a class extending review.forge.integrations. gh, glab, opencode, claude to come.
        mock_file = nil, -- The mock's file, by default in the git dir.
        mock_delay = 800, -- Milliseconds the mock takes to reply, edit or delete, like a forge.
        refresh_interval = 60, -- Seconds between loading threads again, 0 to only load on refresh.
        show_resolved = false, -- Resolved threads under their lines. The picker and quickfix list them either way.
        min_width = 0.6, -- Columns of a thread's text, or below 1 a ratio of the window's.
        max_width = 80,
        rail = "🮇", -- One cell, like 🮇 ▕ on the right, or ▏ ▎ ▍ ▌ on the left.
        editable_mark = "▎", -- Against the rail on what i goes to in a thread, one cell.
        thread_icon = "󰅺",
        synced_icon = "󰄴", -- At a thread's top right when all of it is sent.
        unsynced_icon = "󰝦", -- Instead, when not.
        dirty_icon = "󰝦", -- At a comment's or reply's top right, changed and not sent.
        sending_icons = { "󰪞", "󰪟", "󰪠", "󰪡", "󰪢", "󰪣", "󰪤" }, -- Instead, while sending.
        outdated_icon = "",
        reply_prompt = ">", -- Before a reply, one cell.
    },
    keymaps = {
        open = "<CR>",
        mark_reviewed = "d",
        undo = "u",
        redo = "<C-r>",
        next_hunk = "]h",
        prev_hunk = "[h",
    },
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("review").setup(opts)` | Sets up the commands. |
| `:Review [ref]` | `require("review").start(ref)` | Starts or switches the review and opens the panel. |
| `:ReviewStop` | `require("review").stop()` | Stops reviewing. |
| `:ReviewReset` | `require("review").reset()` | Forgets which files were reviewed. |
| `:ReviewThread` | `require("review").thread()` | Shows the thread the cursor is in or on the line of. |
| `:ReviewThreads` | `require("review").threads()` | Lists the threads in the quickfix list. |
| `:ReviewReply` | `require("review").reply()` | Writes a reply to the thread the cursor is in or on the line of, Enter posts it, Esc or q keeps the draft. |
| - | `require("review").toggle_threads()` | Shows or hides the threads. |
| - | `require("review").next_thread()` / `prev_thread()` | Steps into the next or previous thread, also from inside one. |
| - | `require("review").threads_shown()` | Whether threads are showing. |
| - | `require("review").panel()` | Toggles the panel. |
| - | `require("review").view([view])` | Sets or gives the view. |
| - | `require("review").toggle_view()` | Toggles the view. |
| `:Telescope review` | `require("review").files(opts)` | Picks a changed file. |
| `:Telescope review threads` | `require("review").pick_threads(opts)` | Picks a thread to step into, its options under `threads` in the extension's. |
| - | `require("review").active()` | Whether a review is running. |
| - | `require("review").statuscolumn()` | The diff sign for a `statuscolumn`, also on wrapped rows, like `%{%v:lua.require'review'.statuscolumn()%}`. Once called, signs leave the sign column. |
