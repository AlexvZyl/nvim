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
    signs = { committed = "│", uncommitted = "╎", deleted_number = "•" },
    -- Pull request threads, new and off by default.
    forge = {
        enabled = false,
        integration = "mock", -- "gh", "glab", or a class extending review.forge.integrations. opencode, claude to come.
        mock_file = nil, -- The mock's file, by default in the git dir.
        mock_delay = 800, -- Milliseconds the mock takes to reply, edit or delete, like a forge.
        comment_mode = "direct", -- Or "review" to add comments to your pending review, started when none. GitHub only.
        refresh_interval = 60, -- Seconds between loading threads again, 0 to only load on refresh.
        show_resolved = false, -- Resolved threads under their lines and in the picker. The quickfix lists them either way.
        times = false, -- When each comment was written, as "time author".
        time_format = "%H:%M", -- For os.date, like "%Y-%m-%d %H:%M" with the date.
        min_width = 100, -- Columns of a thread, rails included, or below 1 a ratio of the window's.
        max_width = 100,
        rail = "┃", -- One cell, like ┃ │ centered, 🮇 ▕ on the right, or ▏ ▎ ▍ ▌ on the left.
        border = { top = "", bottom = "" }, -- Repeated across a row above and below each thread, like ━, or "" for none.
        selected_icon = "\u{eb70}", -- Against the rail on the text i goes to in a thread, one cell.
        thread_icon = "󰅺",
        synced_icon = "󰄴", -- At a thread's top right when all of it is sent.
        unsynced_icon = "󰝦", -- Instead, when not.
        dirty_icon = "󰝦", -- At a comment's or reply's top right, changed and not sent.
        sending_icons = { "󰪞", "󰪟", "󰪠", "󰪡", "󰪢", "󰪣", "󰪤", "󰪥", "󰝦" }, -- Instead, while sending.
        resolved_icon = "\u{f017f}", -- In place of the thread icon on resolved threads.
        outdated_icon = "\u{f41f}", -- Then on outdated ones.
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
| `:ReviewComment` | `require("review").comment()` | Starts a thread on the cursor line, Enter posts it, Esc or q keeps the draft, or drops it when empty. |
| - | `require("review").toggle_threads()` | Shows or hides the threads. |
| - | `require("review").next_thread()` / `prev_thread()` | Steps into the next or previous thread, also from inside one. |
| - | `require("review").next_thread_end()` / `prev_thread_end()` | Steps to the end of the next or previous thread, like `]M`, first the one the cursor is in. |
| - | `require("review").threads_shown()` | Whether threads are showing. |
| - | `require("review").panel()` | Toggles the panel. |
| - | `require("review").view([view])` | Sets or gives the view. |
| - | `require("review").toggle_view()` | Toggles the view. |
| `:Telescope review` | `require("review").files(opts)` | Picks a changed file. |
| `:Telescope review threads` | `require("review").pick_threads(opts)` | Picks a thread to step into, its options under `threads` in the extension's. |
| - | `require("review").active()` | Whether a review is running. |
| - | `require("review").statuscolumn()` | The diff sign for a `statuscolumn`, also on wrapped rows, like `%{%v:lua.require'review'.statuscolumn()%}`. Once called, signs leave the sign column. |
