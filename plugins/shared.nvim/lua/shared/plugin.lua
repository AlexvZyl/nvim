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

-- Whether Neovim is at least the version, else says once that the plugin needs it, for setup to return.
function M.supports(name, version)
    if vim.fn.has("nvim-" .. version) == 1 then
        return true
    end
    vim.notify_once(("%s needs Neovim %s+"):format(name, version), vim.log.levels.WARN)
    return false
end

-- Groups linked to others, or set to attributes when given a table, as defaults so colorschemes can override them.
function M.link(groups)
    for group, link in pairs(groups) do
        local hl = type(link) == "table" and link or { link = link }
        vim.api.nvim_set_hl(0, group, vim.tbl_extend("force", hl, { default = true }))
    end
end

-- Buffers that stand in for the one before them, like prompts.
local stand_in_filetypes = { noice = true, TelescopePrompt = true, [""] = true }
local main

-- The buffer a global bar describes: the current one, or the last one before it when in a float or a prompt.
function M.main_buf()
    local buf = vim.api.nvim_get_current_buf()
    local stand_in = stand_in_filetypes[vim.bo[buf].filetype]
        or vim.api.nvim_win_get_config(0).relative ~= ""
    if not stand_in or not (main and vim.api.nvim_buf_is_valid(main)) then
        main = buf
    end
    return main
end

-- Closes windows split from the window while it shows its current buffer, unless allowed, for windows a plugin lays
-- out itself. The sizes go back to before the split, as closing gives its space to a neighbour.
function M.no_splits(win, allow)
    local buf = vim.api.nvim_win_get_buf(win)
    local layout, closing = vim.fn.winrestcmd(), false
    local function guarding()
        return vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf
    end
    vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
        callback = function()
            if not guarding() then
                return true
            end
            if
                not closing
                and vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage()
            then
                layout = vim.fn.winrestcmd()
            end
        end,
    })
    vim.api.nvim_create_autocmd("WinNew", {
        callback = function()
            if not guarding() then
                return true
            end
            local new = vim.api.nvim_get_current_win()
            if
                vim.api.nvim_win_get_config(new).relative == ""
                and vim.fn.win_getid(vim.fn.winnr("#")) == win
                and not (allow and allow())
            then
                closing = true
                vim.schedule(function()
                    if vim.api.nvim_win_is_valid(new) then
                        pcall(vim.api.nvim_win_close, new, true)
                    end
                    if vim.api.nvim_win_is_valid(win) then
                        vim.api.nvim_set_current_win(win)
                        vim.cmd(layout)
                    end
                    closing = false
                end)
            end
        end,
    })
end

return M
