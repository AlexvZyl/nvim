local M = {}

local relative = true
-- Loaded on first draw, as it may not be on the runtimepath yet.
local review

-- The whole column in one call, which is cheaper than an item for each part. Review's sign goes on every row, wrapped
-- ones too, which draw %s as SignColumn, so they get spaces in the line number's highlight instead, like a diff's.
function M.draw()
    review = review or require("review")
    local v = vim.v
    local number = relative and v.relnum or 0
    return "%#LineNr# %*"
        .. review.statuscolumn()
        .. (v.virtnum ~= 0 and "  " or "%s")
        .. "%="
        .. (number ~= 0 and number or v.lnum)
        .. "%*  "
end

local STATUSCOLUMN = "%{%v:lua.require'alex.native.statuscolumn'.draw()%}"

function M.relative()
    relative, vim.o.relativenumber = true, true
    vim.opt.statuscolumn = STATUSCOLUMN
end

function M.absolute()
    relative, vim.o.relativenumber = false, false
    vim.opt.statuscolumn = STATUSCOLUMN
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

-- The cmdwin's own column is a ':', which the inherited number and sign columns would pad.
vim.api.nvim_create_autocmd("CmdwinEnter", {
    callback = function()
        vim.wo.number, vim.wo.relativenumber, vim.wo.signcolumn = false, false, "no"
    end,
})

M.relative()

return M
