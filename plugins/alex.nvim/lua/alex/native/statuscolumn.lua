local M = {}

-- Review's sign on every row, wrapped ones too. Wrapped rows draw %s as SignColumn, so they get spaces in the
-- line number's highlight instead, like a diff's.
local SIGNS = "%{%v:lua.require'review'.statuscolumn()%}%{%v:virtnum?'  ':'%s'%}"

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
