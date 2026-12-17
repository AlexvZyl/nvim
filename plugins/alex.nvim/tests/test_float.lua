require("alex.native.float")

local T = {}

local function open_float(enter)
    return vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), enter, {
        relative = "editor",
        row = 0,
        col = 0,
        width = 5,
        height = 1,
    })
end

-- Another window opened and closed from the float would otherwise send the cursor to the first window.
function T.closing_a_float_returns_to_the_window_it_was_entered_from()
    vim.cmd("silent! only | vsplit | wincmd l")
    local right = vim.api.nvim_get_current_win()
    local float = open_float(false)
    vim.api.nvim_set_current_win(float)
    vim.api.nvim_win_close(open_float(true), true)
    vim.api.nvim_win_close(float, true)
    assert(vim.api.nvim_get_current_win() == right, vim.fn.winnr())
end

return T
