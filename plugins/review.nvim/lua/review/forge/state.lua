-- The forge's state, shared by its modules.
---@class review.ForgeState
---@field integration review.Integration? Nil while stopped
---@field threads review.Thread[] Of the pull request, as last loaded
---@field new_threads review.Thread[] Started here and not sent yet, without comments
---@field missing_reason string? Why there are no threads, like no pull request
---@field open_counts table<string, integer> Unresolved threads by repo path, outdated ones too, for the panel
---@field shown boolean Toggled off hides the marks. Kept across reviews
---@field drafts review.Drafts
---@field open_reply review.Reply? The reply or edit open
---@field open_view review.View? The thread the cursor stepped into
---@field cursors table<integer, table> Where the cursor was by window, to step into threads it moves past
---@field generation integer Bumped on stop, so callbacks of a stopped forge are dropped
local M = {
    threads = {},
    new_threads = {},
    open_counts = {},
    shown = true,
    drafts = require("review.forge.drafts").new(),
    cursors = {},
    generation = 0,
}

-- Where the cursor is in the window, to tell how it moved next.
function M.cursor_at(bufnr, line)
    return { bufnr = bufnr, line = line, tick = vim.b[bufnr].changedtick }
end

function M.warn(message)
    vim.notify(message, vim.log.levels.WARN)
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
