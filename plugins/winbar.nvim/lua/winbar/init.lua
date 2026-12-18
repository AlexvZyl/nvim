local buffer = require("winbar.buffer")
local config = require("winbar.config")

local M = {}

-- The bar of the filetype or buftype, else the file's icon and name. Escaped, as % starts a statusline item.
function M.file_part()
    local modified = not buffer.modifiable() and " " or vim.bo.modified and " ●" or ""
    local bar = config.options.bars[vim.bo.filetype] or config.options.bars[vim.bo.buftype]
    local text
    if bar then
        local name = type(bar.name) == "function" and bar.name() or bar.name
        text = "  " .. bar.icon .. " " .. name .. (bar.hide_modified and "" or modified)
    elseif buffer.filename() == "" then
        text = "    [No Name]" .. modified
    else
        text = "  " .. (buffer.icon() or "") .. " " .. buffer.parent() .. buffer.filename() .. modified
    end
    return text:find("%", 1, true) and (text:gsub("%%", "%%%%")) or text
end

-- Neovim's diagnostic status with spaces for colons, when vim.diagnostic was loaded by something else.
function M.diagnostics_part()
    if package.loaded["vim.diagnostic"] == nil or not vim.diagnostic.is_enabled({ bufnr = 0 }) then
        return ""
    end
    return (vim.diagnostic.status(0):gsub(":(%d+%%#%))", " %1"))
end

-- The winbar of the current window.
function M.get_winbar()
    local right_part = config.options.right_part()
    return config.options.left_part() .. (right_part == "" and "" or "%=" .. right_part)
end

local function excluded()
    return vim.tbl_contains(config.options.exclude, vim.bo.filetype)
        or vim.api.nvim_win_get_config(0).relative ~= ""
end

function M.set_winbar()
    if excluded() then
        return
    end
    local winbar = config.options.events and M.get_winbar() or "%{%v:lua.require'winbar'.get_winbar()%}"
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
    -- Custom parts render on each redraw unless given events.
    if opts and (opts.left_part or opts.right_part) then
        config.options.events = opts.events
    end
    local group = vim.api.nvim_create_augroup("winbar", { clear = true })
    vim.api.nvim_create_autocmd(
        { "BufWinEnter", "WinEnter" },
        { group = group, callback = M.set_winbar }
    )
    -- Every window, as each has its own winbar.
    local function set_winbars()
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            vim.api.nvim_win_call(win, M.set_winbar)
        end
    end
    for _, event in ipairs(config.options.events or {}) do
        local name, pattern = event:match("^(%S+)%s*(.*)$")
        vim.api.nvim_create_autocmd(name, {
            group = group,
            pattern = pattern ~= "" and pattern or nil,
            callback = set_winbars,
        })
    end
end

return M
