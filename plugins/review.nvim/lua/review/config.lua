local defaults = {
    -- Ref to review against by default.
    base = "dev",
    -- Panel width in columns, or below 1 a ratio of the editor's.
    width = 60,
    -- Directory levels to group files by.
    depth = 2,
    -- Below diagnostic signs at 10.
    sign_priority = 6,
    -- Whether gitsigns, when loaded, hides its signs and highlights during a review, as they diff against another base.
    disable_gitsigns = true,
    -- Whether the panel's progress shows the percentage beside its icon.
    percent = true,
    -- One or two cells each. deleted_number goes where deleted lines have no number.
    signs = { committed = "▏", uncommitted = "", deleted_number = "•" },
    -- "since_review": changes since each file was reviewed. "all": changes since the merge base.
    view = "since_review",
    -- What marking reviewed keeps: "content", the file as on disk, so later edits bring it back, or "git", the file
    -- as in HEAD, so only commits do. Both keep git blob hashes, so progress carries over when switching.
    tracking = "content",
    -- Comments on the branch's pull request. Off by default while it is new.
    forge = {
        enabled = false,
        -- A name from forge/integrations, or a class extending review.forge.integrations. "mock" keeps pull requests
        -- in a JSON file, "gh" GitHub's and "glab" GitLab's, "opencode" and "claude" are to be implemented.
        integration = "mock",
        -- The mock's file, by default in the git dir.
        mock_file = nil,
        -- "direct" posts comments at once. "review" adds them to our pending review, or GitLab draft notes, for
        -- :ReviewSubmit.
        comment_mode = "direct",
        -- Seconds between loading the threads again, for comments others post. 0 to only load on refresh.
        refresh_interval = 60,
        -- Whether comments show when they were written, as "time author", in os.date's format, or days ago when not
        -- today.
        times = false,
        time_format = "%H:%M",
        -- In others' comments, whether to hide what is after their last --- line, like a bot's footer, and HTML
        -- comments.
        hide_footers = true,
        hide_html_comments = true,
        -- Optional function(author): string, for the name shown above each comment, like to drop a suffix.
        author_name = nil,
        -- Whether resolved threads show under their lines and in the threads picker. The quickfix lists them either
        -- way.
        show_resolved = false,
        -- Milliseconds the mock takes to reply, edit or delete, like a forge's process.
        mock_delay = 800,
        -- Columns of a thread, rails included, or below 1 a ratio of the window's. Threads also fit the window.
        min_width = 120,
        max_width = 120,
        -- One cell each side, like ▏ ▎ hugging the thread's left edge on both, ▕ 🮇 on the right to hug its right,
        -- or ┃ │ centered. The right one is on the window's background.
        rail = { left = "▏", right = "▏" },
        -- Cells before the rail, like to put it under a statuscolumn's sign.
        rail_col = 0,
        -- Repeated across a row above and below each thread, like ━, or "" for none.
        border = { top = "", bottom = "" },
        -- Around each thread button's label, as { left, right } or a single string for both sides.
        button_edges = { left = "[", right = "]" },
        -- Against the rail on the text i goes to in a thread, one cell.
        selected_icon = "\u{eb70}",
        thread_icon = "󰅺",
        -- At a thread's top right: all of it sent, or not.
        synced_icon = "󰄴",
        unsynced_icon = "󰝦",
        -- At a comment's or the reply's top right: changed and not sent, then while sending.
        dirty_icon = "󰝦",
        -- Spun through from the first while sending, like the panel's progress.
        sending_icons = { "󰪞", "󰪟", "󰪠", "󰪡", "󰪢", "󰪣", "󰪤", "󰪥", "󰝦" },
        -- In place of the thread icon on resolved threads, then with a comment in our pending review, then on
        -- outdated ones, then on ones started here and not posted, in the pending colour in review mode.
        resolved_icon = "\u{f017f}",
        pending_icon = "\u{f11bf}",
        outdated_icon = "\u{f0817}",
        local_icon = "\u{f0182}",
        approved_icon = "\u{f0513}",
        unapproved_icon = "\u{f0514}",
    },
    -- A window under the panel listing the reviewed files, where marking reviewed brings them back. height is in
    -- rows, or below 1 a ratio of the panel's column.
    viewed = { enabled = true, icon = "\u{f0208}", height = 0.33 },
    -- False to unmap.
    keymaps = {
        -- In the panel.
        open = "<CR>",
        next_file = "]f",
        prev_file = "[f",
        mark_reviewed = "d",
        undo = "u",
        redo = "<C-r>",
        -- In buffers.
        next_hunk = "]h",
        prev_hunk = "[h",
    },
}

local M = require("shared.plugin").config(defaults)

-- The author as shown, which only changes how they are named, not who they are.
function M.author_name(author)
    local format = M.options.forge.author_name
    return format and format(author) or author
end

function M.set_highlights()
    -- Default links, so colorschemes can override them.
    local groups = {
        ReviewAdd = "DiffAdd",
        ReviewAddNr = "DiffAdd",
        ReviewDelete = "DiffDelete",
        ReviewDeleteNr = "DiffDelete",
        ReviewSignLocalAdd = "ReviewSignAdd",
        ReviewSignLocalDelete = "ReviewSignDelete",
        ReviewLocalAdd = "ReviewAdd",
        ReviewLocalAddNr = "ReviewAddNr",
        ReviewLocalDelete = "ReviewDelete",
        ReviewLocalDeleteNr = "ReviewDeleteNr",
        ReviewPanelLine = "CursorLine",
        ReviewPanelDir = "Directory",
        ReviewPanelNr = "CursorLineNr",
        ReviewChanged = "Changed",
        ReviewNew = "Added",
        ReviewPanelAdded = "Added",
        ReviewPanelRemoved = "Removed",
        ReviewPanelDeleted = { strikethrough = true },
        ReviewThread = "DiagnosticVirtualLinesInfo",
        ReviewPanelThreads = "DiagnosticInfo",
        ReviewPanelApproved = "WinBar",
        ReviewPanelUnapproved = "WinBar",
        ReviewThreadAuthor = "Title",
        ReviewThreadPlaceholder = "Comment",
        ReviewThreadTime = "Comment",
        ReviewThreadButton = "Pmenu",
        ReviewThreadButtonSelected = "PmenuSel",
        ReviewThreadResolvedIcon = "DiagnosticOk",
        ReviewThreadPendingIcon = "Statement",
        ReviewThreadOutdatedIcon = "DiagnosticWarn",
        ReviewThreadLocalIcon = "DiagnosticWarn",
    }
    require("shared.plugin").link(groups)
    local function hl(name)
        return vim.api.nvim_get_hl(0, { name = name, link = false })
    end
    -- The sign in its colour on the line's background, so the gutter reads as part of the changed line.
    require("shared.plugin").link({
        ReviewSignAdd = { fg = hl("Added").fg, bg = hl("ReviewAdd").bg },
        ReviewSignDelete = { fg = hl("Removed").fg, bg = hl("ReviewDelete").bg },
        -- Like the line numbers, on the deleted line's background.
        ReviewDeleteNumber = { fg = hl("LineNr").fg, bg = hl("ReviewDeleteNr").bg },
        ReviewLocalDeleteNumber = { fg = hl("LineNr").fg, bg = hl("ReviewLocalDeleteNr").bg },
    })
    local thread, comment, author, added =
        hl("ReviewThread"), hl("Comment"), hl("ReviewThreadAuthor"), hl("Added")
    local derived = {
        -- On the threads' background: dimmed when resolved, the text, and the authors.
        ReviewThreadResolved = { fg = comment.fg, bg = thread.bg, italic = comment.italic },
        ReviewThreadResolvedHeader = {
            fg = comment.fg,
            bg = thread.bg,
            italic = comment.italic,
            bold = true,
        },
        ReviewThreadText = { fg = hl("Normal").fg, bg = thread.bg },
        -- Unseen on the thread, like smoothscroll's <<<.
        ReviewThreadHidden = { fg = thread.bg, bg = thread.bg },
        -- The rail on the thread's background, where nothing is under it, like over smoothscroll's <<<.
        ReviewThreadRailCell = { fg = thread.fg, bg = thread.bg },
        ReviewThreadResolvedRailCell = { fg = comment.fg, bg = thread.bg },
        ReviewThreadHeader = { fg = author.fg, bg = thread.bg, bold = true },
        ReviewThreadSynced = { fg = added.fg, bg = thread.bg },
        ReviewThreadUnsynced = { fg = author.fg, bg = thread.bg },
        ReviewThreadDirty = { fg = author.fg, bg = thread.bg },
        ReviewThreadSending = { fg = author.fg, bg = thread.bg },
        -- Only the colour, over the line's or the thread's background.
        ReviewThreadRail = { fg = thread.fg },
        ReviewThreadResolvedRail = { fg = comment.fg },
        ReviewThreadEditable = { fg = added.fg },
        -- Background only, to put over syntax highlights.
        ReviewDeleteBackground = { bg = hl("ReviewDelete").bg },
        ReviewLocalDeleteBackground = { bg = hl("ReviewLocalDelete").bg },
    }
    for group, attributes in pairs(derived) do
        vim.api.nvim_set_hl(0, group, attributes)
    end
    -- CursorLineNr on changed lines, with their background.
    local cursor = hl("CursorLineNr")
    for _, group in ipairs({
        "ReviewAddNr",
        "ReviewLocalAddNr",
        "ReviewDeleteNr",
        "ReviewLocalDeleteNr",
    }) do
        vim.api.nvim_set_hl(
            0,
            group:gsub("Nr$", "CursorNr"),
            vim.tbl_extend("force", cursor, { bg = hl(group).bg })
        )
    end
end

return M
