local defaults = {
    -- Ref to review against by default.
    base = "dev",
    -- Panel width in columns, or below 1 a ratio of the editor's.
    width = 60,
    -- Directory levels to group files by.
    depth = 2,
    -- Below diagnostic signs at 10.
    sign_priority = 6,
    -- One or two cells each.
    signs = { committed = "│", uncommitted = "╎" },
    -- "since_review": changes since each file was reviewed. "all": changes since the merge base.
    view = "since_review",
    -- Comments on the branch's pull request. Off by default while it is new.
    forge = {
        enabled = false,
        -- A name from forge/integrations, or a class extending review.forge.integrations. "mock" keeps pull requests
        -- in a JSON file, "gh", "glab", "opencode" and "claude" are to be implemented.
        integration = "mock",
        -- The mock's file, by default in the git dir.
        mock_file = nil,
        -- Seconds between loading the threads again, for comments others post. 0 to only load on refresh.
        refresh_interval = 60,
        -- Whether resolved threads show under their lines. The picker and quickfix list them either way.
        show_resolved = false,
        -- Milliseconds the mock takes to reply, edit or delete, like a forge's process.
        mock_delay = 800,
        -- Columns of a thread's text, or below 1 a ratio of the window's. Threads also fit the window.
        min_width = 0.6,
        max_width = 80,
        -- One cell, like 🮇 ▕ on the right, or ▏ ▎ ▍ ▌ on the left.
        rail = "🮇",
        editable_mark = "▎",
        thread_icon = "󰅺",
        -- At a thread's top right: all of it sent, or not.
        synced_icon = "󰄴",
        unsynced_icon = "󰝦",
        -- At a comment's or the reply's top right: changed and not sent, then while sending.
        dirty_icon = "󰝦",
        -- Spun through while sending, like the panel's progress.
        sending_icons = { "󰪞", "󰪟", "󰪠", "󰪡", "󰪢", "󰪣", "󰪤" },
        outdated_icon = "",
        -- Before a reply, one cell.
        reply_prompt = ">",
    },
    -- False to unmap.
    keymaps = {
        -- In the panel.
        open = "<CR>",
        mark_reviewed = "d",
        undo = "u",
        redo = "<C-r>",
        -- In buffers.
        next_hunk = "]h",
        prev_hunk = "[h",
    },
}

local M = require("shared.plugin").config(defaults)

function M.set_highlights()
    -- Default links, so colorschemes can override them.
    local groups = {
        ReviewAdd = "DiffAdd",
        ReviewAddNr = "DiffAdd",
        ReviewDelete = "DiffDelete",
        ReviewDeleteNr = "DiffDelete",
        ReviewSignAdd = "Added",
        ReviewSignDelete = "Removed",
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
        ReviewThreadAuthor = "Title",
    }
    require("shared.plugin").link(groups)
    -- On the threads' background: dimmed when resolved, the text, and the authors.
    local thread_bg = vim.api.nvim_get_hl(0, { name = "ReviewThread", link = false }).bg
    local comment = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
    vim.api.nvim_set_hl(
        0,
        "ReviewThreadResolved",
        { fg = comment.fg, bg = thread_bg, italic = comment.italic }
    )
    vim.api.nvim_set_hl(
        0,
        "ReviewThreadResolvedHeader",
        { fg = comment.fg, bg = thread_bg, italic = comment.italic, bold = true }
    )
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    local author = vim.api.nvim_get_hl(0, { name = "ReviewThreadAuthor", link = false })
    vim.api.nvim_set_hl(0, "ReviewThreadText", { fg = normal.fg, bg = thread_bg })
    vim.api.nvim_set_hl(0, "ReviewThreadHeader", { fg = author.fg, bg = thread_bg, bold = true })
    -- Only the rails' colour, over the line's background.
    vim.api.nvim_set_hl(
        0,
        "ReviewThreadRail",
        { fg = vim.api.nvim_get_hl(0, { name = "ReviewThread", link = false }).fg }
    )
    vim.api.nvim_set_hl(0, "ReviewThreadResolvedRail", { fg = comment.fg })
    -- Only the colour, over the thread's background.
    vim.api.nvim_set_hl(
        0,
        "ReviewThreadEditable",
        { fg = vim.api.nvim_get_hl(0, { name = "Added", link = false }).fg }
    )
    vim.api.nvim_set_hl(
        0,
        "ReviewThreadSynced",
        { fg = vim.api.nvim_get_hl(0, { name = "Added", link = false }).fg, bg = thread_bg }
    )
    vim.api.nvim_set_hl(0, "ReviewThreadUnsynced", { fg = author.fg, bg = thread_bg })
    vim.api.nvim_set_hl(0, "ReviewThreadDirty", { fg = author.fg, bg = thread_bg })
    vim.api.nvim_set_hl(0, "ReviewThreadSending", { fg = author.fg, bg = thread_bg })
    -- Background only, to put over syntax highlights.
    for _, group in ipairs({ "ReviewDelete", "ReviewLocalDelete" }) do
        vim.api.nvim_set_hl(
            0,
            group .. "Background",
            { bg = vim.api.nvim_get_hl(0, { name = group, link = false }).bg }
        )
    end
    -- CursorLineNr on changed lines, with their background.
    local cursor = vim.api.nvim_get_hl(0, { name = "CursorLineNr", link = false })
    for _, group in ipairs({
        "ReviewAddNr",
        "ReviewLocalAddNr",
        "ReviewDeleteNr",
        "ReviewLocalDeleteNr",
    }) do
        local bg = vim.api.nvim_get_hl(0, { name = group, link = false }).bg
        vim.api.nvim_set_hl(
            0,
            group:gsub("Nr$", "CursorNr"),
            vim.tbl_extend("force", cursor, { bg = bg })
        )
    end
end

return M
