local M = {}

M.enabled = false

function M.setup()
    -- default.nvim's colour for the side windows, which no-neck-pain takes only as hex.
    local background = vim.api.nvim_get_hl(0, { name = "NoNeckPain" }).bg
    require("no-neck-pain").setup({
        width = 140,
        buffers = { colors = { background = background and ("#%06x"):format(background) } },
        autocmds = {
            skipEnteringNoNeckPainBuffer = true,
        },
    })
    -- Its colour repaints the side windows' separators too, hiding the left border, so they get the global one's
    -- line back, on the side's background.
    local colors = require("no-neck-pain.colors")
    local init = colors.init
    colors.init = function(win, side)
        init(win, side)
        if win and vim.api.nvim_win_is_valid(win) then
            local separator = vim.api.nvim_get_hl(0, { name = "WinSeparator", link = false })
            separator.bg = background
            vim.api.nvim_set_hl(vim.api.nvim_get_hl_ns({ winid = win }), "WinSeparator", separator)
        end
    end
    require("alex.keymaps").no_neck_pain()
end

function M.toggle()
    M.enabled = not M.enabled
    vim.cmd.NoNeckPain()
    require("statusline").refresh()
end

function M.enable()
    if not M.enabled then
        M.toggle()
    end
end

function M.disable()
    if M.enabled then
        M.toggle()
    end
end

return M
