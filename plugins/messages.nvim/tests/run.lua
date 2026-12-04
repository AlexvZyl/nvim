-- nvim --clean --headless -c "luafile tests/run.lua", with FILTER=text to run the tests with it in their name.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(root .. "/../shared.nvim")
vim.opt.rtp:append(root .. "/after")
package.path = root .. "/?.lua;" .. package.path
vim.o.report, vim.o.showmode = 10000, false
vim.o.columns, vim.o.lines, vim.o.laststatus, vim.o.winborder = 100, 30, 3, "rounded"

-- ui2 does not attach without a UI, so it is told there is one.
local list_uis = vim.api.nvim_list_uis
vim.api.nvim_list_uis = function()
    return { {} }
end
require("messages").setup({ timeout = 200, cmdline = { offset = 10 } })
vim.api.nvim_list_uis = list_uis

require("shared.test").run(root)
