local plugin = require("shared.plugin")

local T = {}

-- Once, so setup called again does not say it again.
function T.supports_says_once_when_neovim_is_too_old()
    local notified, notify_once = {}, vim.notify_once
    vim.notify_once = function(message, level)
        if not vim.tbl_contains(notified, message) then
            table.insert(notified, message)
        end
        return true, level
    end
    local current, old = plugin.supports("now.nvim", "0.1"), plugin.supports("future.nvim", "99.0")
    plugin.supports("future.nvim", "99.0")
    vim.notify_once = notify_once
    assert(current and not old, vim.inspect({ current, old }))
    assert(vim.deep_equal(notified, { "future.nvim needs Neovim 99.0+" }), vim.inspect(notified))
end

return T
