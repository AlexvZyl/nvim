-- What the plugins share at runtime, in one module as each takes a while to find at startup.
local M = {}

-- The options of a plugin, the defaults until set up with others over them.
function M.config(defaults)
    local config = { options = vim.deepcopy(defaults) }
    function config.set(opts)
        config.options = vim.tbl_deep_extend("force", defaults, opts or {})
    end
    return config
end

-- Groups linked to others, or set to attributes when given a table, as defaults so colorschemes can override them.
function M.link(groups)
    for group, link in pairs(groups) do
        local hl = type(link) == "table" and link or { link = link }
        vim.api.nvim_set_hl(0, group, vim.tbl_extend("force", hl, { default = true }))
    end
end

-- Closes windows split from the window while it shows its current buffer, unless allowed, for windows a plugin lays
-- out itself.
function M.no_splits(win, allow)
    local buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_create_autocmd("WinNew", {
        callback = function()
            if not (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf) then
                return true
            end
            local new = vim.api.nvim_get_current_win()
            if
                vim.api.nvim_win_get_config(new).relative == ""
                and vim.fn.win_getid(vim.fn.winnr("#")) == win
                and not (allow and allow())
            then
                vim.schedule(function()
                    if vim.api.nvim_win_is_valid(new) then
                        pcall(vim.api.nvim_win_close, new, true)
                    end
                    if vim.api.nvim_win_is_valid(win) then
                        vim.api.nvim_set_current_win(win)
                    end
                end)
            end
        end,
    })
end

return M
