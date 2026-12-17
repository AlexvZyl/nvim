-- Closing a float you are in returns to the window you entered it from.
local M = {}

local GROUP = "ui_float_return"

local function is_float(win)
    return vim.api.nvim_win_get_config(win).relative ~= ""
end

function M.enable()
    local group = vim.api.nvim_create_augroup(GROUP, { clear = true })
    vim.api.nvim_create_autocmd("WinEnter", {
        group = group,
        callback = function()
            local win, previous =
                vim.api.nvim_get_current_win(), vim.fn.win_getid(vim.fn.winnr("#"))
            if is_float(win) and previous ~= 0 and not is_float(previous) then
                vim.w[win].float_return_win = previous
            end
        end,
    })
    -- Neovim goes to the previous window, else the first, and a window opened from the float leaves none.
    vim.api.nvim_create_autocmd("WinClosed", {
        group = group,
        nested = true,
        callback = function(ev)
            local win = tonumber(ev.match)
            local return_win = vim.w[win].float_return_win
            if
                win == vim.api.nvim_get_current_win()
                and return_win
                and vim.api.nvim_win_is_valid(return_win)
            then
                vim.api.nvim_set_current_win(return_win)
            end
        end,
    })
end

function M.disable()
    pcall(vim.api.nvim_del_augroup_by_name, GROUP)
end

return M
