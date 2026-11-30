-- nvim --clean --headless -c "luafile tests/bench.lua", with FILTER=text to run the benchmarks with it in their name.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(root .. "/../shared.nvim")
package.path = root .. "/?.lua;" .. package.path

-- At startup, in a new process each.
require("shared.bench").cold("startup", 20, function()
    require("lang").setup()
end)

vim.o.report = 10000
-- No clients to format with.
vim.notify = function(...) end
require("lang").setup()
local completion = require("lang.completion")
local bench = require("shared.bench")

-- Every item of a completion goes through it.
bench.run("format item", 5000, function()
    completion.format_item({ label = "name(arg)", detail = "string", kind = 6 })
end, "us")
bench.run("format long item", 5000, function()
    completion.format_item({ label = ("x"):rep(40), detail = ("y"):rep(60), kind = 3 })
end, "us")
bench.run("format multibyte", 5000, function()
    completion.format_item({ label = ("é"):rep(30), detail = ("é"):rep(60), kind = 3 })
end, "us")

-- Trimming a long buffer, without a client to format with.
local lines = {}
for i = 1, 5000 do
    lines[i] = "line " .. i .. (i % 3 == 0 and "   " or "")
end
vim.cmd.enew()
bench.run("format buffer", 50, function()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    require("lang").format_buffer()
end, "ms")

-- Starting treesitter on a buffer.
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local a = 1" })
vim.bo.filetype = "lua"
bench.run("treesitter", 200, function()
    vim.api.nvim_exec_autocmds("FileType", { pattern = "lua" })
end, "ms")
bench.finish()
