# review.nvim

Review the current branch against a base ref, in place.

## Setup

```lua
require("review").setup({
    base = "dev", -- Ref :Review compares the branch against without one, from their merge base.
    width = 60, -- Panel columns, or below 1 a ratio of the editor's, like 0.25.
    depth = 2, -- Directory levels the panel groups files under: lua/review/ui/panel.lua under lua/review.
    sign_priority = 6, -- Of the diff signs, below diagnostics' 10.
    disable_gitsigns = true, -- Hides gitsigns' signs and highlights during a review, when it is loaded.
    view = "since_review", -- Changes since each file was marked reviewed, or "all" for every change against the base.
    tracking = "content", -- Reviewed as on disk, so edits bring a file back, or "git" for as in HEAD, so only commits do.
    percent = true, -- Whether the panel's progress shows the percentage beside its icon.
    -- One or two cells each: committed and uncommitted changed lines, and the number column of deleted lines.
    signs = { committed = "▏", uncommitted = "", deleted_number = "•" },
    -- Pull request threads, new and off by default.
    forge = {
        enabled = false,
        integration = "mock", -- "gh", "glab", or a class extending review.forge.integrations. "mock" keeps threads in a JSON file.
        mock_file = nil, -- The mock's file, by default in the git dir.
        mock_delay = 800, -- Milliseconds the mock takes to reply, edit or delete, like a forge.
        comment_mode = "direct", -- Posts at once, or "review" to add to your pending review, for :ReviewSubmit.
        refresh_interval = 60, -- Seconds between loading threads again, for others' comments. 0 to only load on refresh.
        show_resolved = false, -- Resolved threads under their lines and in the picker. The quickfix lists them either way.
        times = false, -- When each comment was written, as "time author".
        time_format = "%H:%M", -- For os.date, for today's comments. Older ones show days ago.
        author_name = nil, -- Optional function(author): string for the name shown above each comment.
        hide_footers = true, -- In others' comments, what is after their last --- line, like a bot's footer.
        hide_html_comments = true, -- In others' comments, <!-- -->.
        min_width = 120, -- Columns of a thread, rails included, or below 1 a ratio of the window's. Fits the window.
        max_width = 120,
        rail = { left = "▏", right = "▏" }, -- One cell each side, like ▏ on both, ▕ hugging the right edge, or ┃ │ centered.
        rail_col = 0, -- Cells before the rail, like to put it under a statuscolumn's sign.
        border = { top = "", bottom = "" }, -- Repeated across a row above and below each thread, like ━, or "" for none.
        button_edges = " ", -- Around thread button labels, as a string for both sides or { left, right }.
        selected_icon = "\u{eb70}", -- Against the rail on the text i goes to in a thread, one cell.
        thread_icon = "󰅺",
        synced_icon = "󰄴", -- At a thread's top right when all of it is sent.
        unsynced_icon = "󰝦", -- Instead, when not.
        dirty_icon = "󰝦", -- At a comment's or reply's top right, changed and not sent.
        sending_icons = { "󰪞", "󰪟", "󰪠", "󰪡", "󰪢", "󰪣", "󰪤", "󰪥", "󰝦" }, -- Instead, while sending.
        resolved_icon = "\u{f017f}", -- In place of the thread icon on resolved threads.
        pending_icon = "\u{f11bf}", -- Then with a comment in your pending review.
        outdated_icon = "\u{f0817}", -- Then on outdated ones, whose line changed since.
        local_icon = "\u{f0182}", -- Then on ones started here and not posted.
        approved_icon = "\u{f0513}", -- In the panel's winbar beside progress when you approved the request.
        unapproved_icon = "\u{f0514}", -- In the panel's winbar beside progress when you have not approved it.
    },
    viewed = {
        enabled = true, -- A window under the panel listing reviewed files. Marking one there brings it back.
        icon = "\u{f0208}", -- Beside "Viewed" in its winbar.
        height = 0.33, -- Rows, or below 1 a ratio of the panel's column.
    },
    -- False to unmap one.
    keymaps = {
        open = "<CR>", -- In the panel: opens the file.
        next_file = "]f", -- Select and open the next or previous file, from the panel or any window while it is open.
        prev_file = "[f",
        mark_reviewed = "d", -- In the panel: an operator marking files reviewed, like dd or dj, and in visual mode. In the viewed window it brings them back.
        undo = "u", -- In the panel: undoes and redoes marking.
        redo = "<C-r>",
        next_hunk = "]h", -- In reviewed buffers.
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
| `:ReviewReply` | `require("review").reply()` | Writes a reply to the thread the cursor is in or on the line of, Enter in normal mode posts it, q keeps the draft. |
| `:ReviewComment` | `require("review").comment()` | Starts a thread on the cursor line, Enter in normal mode posts it, q keeps the draft, or drops it when empty. |
| `:ReviewApprove [body]` | `require("review").approve(body)` | Approves the pull or merge request, with an optional comment body. |
| `:ReviewSubmit [event] [body]` | `require("review").submit(event, body)` | Submits the pending review as `comment`, `approve` or `request_changes`, with `comment_mode = "review"` on GitHub or GitLab. |
| - | `require("review").toggle_threads()` | Shows or hides the threads. |
| - | `require("review").next_thread()` / `prev_thread()` | Steps to the start of the next or previous thread, like `]m`, the one the cursor is in too. |
| - | `require("review").next_thread_end()` / `prev_thread_end()` | Steps to the end of the next or previous thread, like `]M`, the one the cursor is in too. |
| - | `require("review").threads_shown()` | Whether threads are showing. |
| - | `require("review").panel()` | Toggles the panel. |
| - | `require("review").view([view])` | Sets or gives the view. |
| - | `require("review").toggle_view()` | Toggles the view. |
| `:Telescope review` | `require("review").files(opts)` | Picks a changed file. |
| `:Telescope review threads` | `require("review").pick_threads(opts)` | Picks a thread to step into, its options under `threads` in the extension's. `show_resolved = true` lists resolved ones too. |
| - | `require("review").active()` | Whether a review is running. |
| - | `require("review").statuscolumn()` | The diff sign for a `statuscolumn`, also on wrapped rows, like `%{%v:lua.require'review'.statuscolumn()%}`. Once called, signs leave the sign column. |
