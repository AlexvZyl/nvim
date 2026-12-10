-- The forge's state, shared by its modules.
---@class review.ForgeState
---@field integration review.Integration? Nil while stopped
---@field threads review.Thread[] Of the pull request, as last loaded
---@field new_threads review.Thread[] Started here and not sent yet, without comments
---@field missing_reason string? Why there are no threads, like no pull request
---@field found string? The name of the pull request last found, said once
---@field checked boolean? Whether a load came back, as only the first shows its progress
---@field open_counts table<string, integer> Unresolved threads by repo path, outdated ones too, for the panel
---@field shown boolean Toggled off hides the marks. Kept across reviews
---@field drafts review.Drafts
---@field open_thread review.Session? The thread the cursor is in
---@field cursors table<integer, table> Where the cursor was by window, and the view, to step into threads it moves past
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

-- Says the work started, spinning on one message while Neovim's own vim.notify shows them, as only nvim_echo
-- updates a message. Returns the call that says how it ended, nil without a message, and one that changes it.
function M.progress(message)
    local id = "review.progress"
    if debug.getinfo(vim.notify, "S").source ~= "vim/_core/editor" then
        local function say(text)
            vim.notify(text, vim.log.levels.INFO)
        end
        say(message)
        return function(result, level)
            if result then
                vim.notify(result, level or vim.log.levels.INFO)
            end
        end, say
    end
    local spinner = require("shared.spinner").new({})
    local function frame()
        vim.api.nvim_echo({ { spinner:frame() .. " " .. message } }, false, { id = id })
    end
    spinner.on_tick = frame
    frame()
    spinner:start()
    return function(result, level)
        spinner:stop()
        local group = level == vim.log.levels.ERROR and "ErrorMsg"
            or level == vim.log.levels.WARN and "WarningMsg"
            or nil
        -- In the spinner's place when it went well.
        local text = result and (group and result or "\u{f0e1e} " .. result) or ""
        vim.api.nvim_echo({ { text, group } }, result ~= nil, { id = id })
    end, function(text)
        message = text
        frame()
    end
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
