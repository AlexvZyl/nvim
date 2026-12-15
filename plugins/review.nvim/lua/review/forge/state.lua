-- The forge's state, shared by its modules.
---@class review.ForgeState
---@field integration review.Integration? Nil while stopped
---@field threads review.Thread[] Of the pull request, as last loaded
---@field new_threads review.Thread[] Started here and not sent yet, without comments
---@field missing_reason string? Why there are no threads, like no pull request
---@field found string? The name of the pull request last found, said once
---@field approved boolean Whether we approved the pull or merge request
---@field checked boolean? Whether a load came back, as only the first shows its progress
---@field open_counts table<string, integer> Unresolved threads by repo path, outdated ones too, for the panel
---@field shown boolean Toggled off hides the marks. Kept across reviews
---@field drafts review.Drafts
---@field open_thread review.Session? The thread the cursor is in
---@field cursors table<integer, table> Where the cursor was by window, and the view, to step into threads it moves past
---@field progresses table<table, true> Running, to end on reset
---@field generation integer Bumped on stop, so callbacks of a stopped forge are dropped
local M = {
    threads = {},
    new_threads = {},
    open_counts = {},
    approved = false,
    shown = true,
    drafts = require("review.forge.drafts").new(),
    cursors = {},
    progresses = {},
    generation = 0,
}

-- Where the cursor is in the window, to tell how it moved next, and the window's view then.
function M.cursor_at(winid, line)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    return {
        bufnr = bufnr,
        line = line,
        tick = vim.b[bufnr].changedtick,
        view = vim.api.nvim_win_call(winid, vim.fn.winsaveview),
    }
end

function M.warn(message)
    vim.notify(message, vim.log.levels.WARN)
end

-- Says the work started, on one message the forge's progress shares unless an id is given.
function M.progress(message, id)
    local progress = require("shared.progress").new(id or "review.progress", message)
    M.progresses[progress] = true
    return progress
end

-- Stops the forge on the first error, keeping the review running.
function M.guarded(fn)
    return function(...)
        local ok, message = pcall(fn, ...)
        if not ok then
            require("review.forge").stop()
            vim.schedule(function()
                vim.notify(
                    "review.nvim threads stopped after an error, run :Review to resume:\n"
                        .. message,
                    vim.log.levels.ERROR
                )
            end)
        end
    end
end

return M
