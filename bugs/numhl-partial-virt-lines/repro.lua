vim.o.number = true
vim.api.nvim_set_hl(0, "Green", { bg = "#00aa00" })
local lines = {}
for i = 1, 100 do
    lines[i] = "line " .. i
end
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
local ns = vim.api.nvim_create_namespace("repro")
vim.api.nvim_buf_set_extmark(0, ns, 4, 0, { number_hl_group = "Green" })
local virt = {}
for i = 1, 5 do
    virt[i] = { { "virt " .. i } }
end
vim.api.nvim_buf_set_extmark(0, ns, 4, 0, { virt_lines = virt })
vim.fn.winrestview({ topline = 6, topfill = 3, lnum = 10 })
