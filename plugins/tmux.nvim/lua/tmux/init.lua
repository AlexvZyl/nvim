-- Moves between and resizes Neovim windows, and the tmux panes past them.
local M = {}

local options = { resize_step = 1 }

local pane_flags = { h = "-L", j = "-D", k = "-U", l = "-R" }

local function tmux(command, ...)
    if os.getenv("TMUX") then
        vim.system({ "tmux", command, "-t", os.getenv("TMUX_PANE"), ... })
    end
end

function M.navigate(direction)
    -- From a float, which has no neighbours, from the window it was opened from.
    if vim.api.nvim_win_get_config(0).relative ~= "" then
        vim.cmd.wincmd("p")
    end
    local winnr = vim.fn.winnr()
    vim.cmd.wincmd(direction)
    if vim.fn.winnr() == winnr then
        tmux("select-pane", pane_flags[direction])
    end
end

-- Moves the edge after the window, else the one before it, else the tmux pane's.
function M.resize(direction)
    local vertical = direction == "j" or direction == "k"
    local after, before = vertical and "j" or "l", vertical and "k" or "h"
    local delta = (direction == "h" or direction == "k") and -options.resize_step
        or options.resize_step
    local move = vertical and vim.fn.win_move_statusline or vim.fn.win_move_separator
    local winnr = vim.fn.winnr()
    if vim.fn.winnr(after) ~= winnr then
        move(0, delta)
    elseif vim.fn.winnr(before) ~= winnr then
        move(vim.fn.winnr(before), delta)
    else
        tmux("resize-pane", pane_flags[direction], tostring(options.resize_step))
    end
end

function M.setup(opts)
    if not require("shared.plugin").supports("tmux.nvim", "0.10") then
        return
    end
    options = vim.tbl_extend("force", options, opts or {})
end

return M
