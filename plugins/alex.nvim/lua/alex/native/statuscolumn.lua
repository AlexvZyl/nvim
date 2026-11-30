local M = {}

-- Wrapped rows draw no signs, so they get the line's sign that spans whole lines, like a diff's.
local SIGNS = "%{%v:virtnum?v:lua.require'alex.native.statuscolumn'.wrapped_sign():'%s'%}"

-- In the line number's highlight when there is none, as SignColumn would hide a diff's background.
function M.wrapped_sign()
    if vim.v.virtnum > 0 then
        local row = vim.v.lnum - 1
        -- The window's buffer is current while it draws.
        local marks = vim.api.nvim_buf_get_extmarks(
            0,
            -1,
            { row, 0 },
            { row, -1 },
            { type = "sign", details = true, overlap = true }
        )
        local top
        for _, mark in ipairs(marks) do
            local details = mark[4]
            if
                details.sign_text
                and details.line_hl_group
                and (not top or details.priority > top.priority)
            then
                top = details
            end
        end
        if top then
            local text = top.sign_text
            return "%#"
                .. (top.sign_hl_group or "SignColumn")
                .. "#"
                .. text
                .. string.rep(" ", 2 - vim.fn.strdisplaywidth(text))
                .. "%*"
        end
    end
    return "  "
end

function M.relative()
    vim.o.relativenumber = true
    vim.opt.statuscolumn = "%#LineNr# %*" .. SIGNS .. "%=%{v:relnum?v:relnum:v:lnum}%*  "
end

function M.absolute()
    vim.o.relativenumber = false
    vim.opt.statuscolumn = "%#LineNr# %*" .. SIGNS .. "%=%{v:lnum}%*  "
end

function M.terminal()
    vim.opt_local.numberwidth = 1
    vim.opt_local.statuscolumn = " "
end

function M.toggle_relative()
    if vim.o.relativenumber then
        M.absolute()
    else
        M.relative()
    end
end

vim.opt.signcolumn = "yes"
vim.opt.number = true
vim.opt.numberwidth = 4

M.relative()

return M
