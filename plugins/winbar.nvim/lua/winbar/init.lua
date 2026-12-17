local buffer = require("winbar.buffer")
local config = require("winbar.config")

local M = {}

local function text()
    local modified = not buffer.modifiable() and " " or vim.bo.modified and " ●" or ""
    local bar = config.options.bars[vim.bo.filetype] or config.options.bars[vim.bo.buftype]
    if bar then
        local name = type(bar.name) == "function" and bar.name() or bar.name
        return "  " .. bar.icon .. " " .. name .. (bar.hide_modified and "" or modified)
    end
    local name = buffer.filename()
    if name == "" then
        return "    [No Name]" .. modified
    end
    return "  " .. (buffer.icon() or "") .. " " .. buffer.parent() .. name .. modified
end

-- Escaped, as the winbar is a statusline format where % starts an item.
function M.get_winbar()
    local winbar = text()
    return winbar:find("%", 1, true) and (winbar:gsub("%%", "%%%%")) or winbar
end

function M.set_winbar()
    -- Floating windows have none.
    if
        vim.tbl_contains(config.options.exclude, vim.bo.filetype)
        or vim.api.nvim_win_get_config(0).relative ~= ""
    then
        return
    end
    local winbar = M.get_winbar()
    -- Setting it redraws it, which is most of the time when it is the same.
    if vim.api.nvim_get_option_value("winbar", { scope = "local" }) ~= winbar then
        vim.api.nvim_set_option_value("winbar", winbar, { scope = "local" })
    end
end

function M.setup(opts)
    if not require("shared.plugin").supports("winbar.nvim", "0.10") then
        return
    end
    config.set(opts)
    local group = vim.api.nvim_create_augroup("winbar", { clear = true })
    vim.api.nvim_create_autocmd(
        { "BufWritePost", "BufWinEnter", "BufFilePost", "WinEnter", "TermOpen", "BufReadPost" },
        {
            group = group,
            callback = M.set_winbar,
        }
    )
    -- In every window of the buffer, as each has its own winbar.
    local function set_buffer_winbars()
        for _, win in ipairs(vim.fn.win_findbuf(vim.api.nvim_get_current_buf())) do
            vim.api.nvim_win_call(win, M.set_winbar)
        end
    end
    vim.api.nvim_create_autocmd("FileType", { group = group, callback = set_buffer_winbars })
    vim.api.nvim_create_autocmd("OptionSet", {
        group = group,
        pattern = { "modified", "readonly" },
        callback = set_buffer_winbars,
    })
end

return M
