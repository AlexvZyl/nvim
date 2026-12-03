-- nvim --clean --headless -c "luafile tests/bench.lua", with FILTER=text to run the benchmarks with it in their name.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local plugins = root .. "/.."
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(plugins .. "/review.nvim")
vim.opt.rtp:prepend(plugins .. "/shared.nvim")
vim.o.report = 10000
vim.notify = function(...) end
local bench = require("shared.bench")
-- Review's, for its repo and review.
local h = dofile(plugins .. "/review.nvim/tests/helpers.lua")

-- A full redraw of 50 rows, the column drawn on each.
vim.o.lines, vim.o.columns = 52, 120
local function redraw(name)
    bench.run(name, 1000, function()
        vim.cmd("redraw!")
    end, "us")
end

-- Every 3rd line changed and every 5th wrapping twice, so wrapped rows get signs too.
local lines = {}
for i = 1, 200 do
    lines[i] = i % 5 == 0 and ("word "):rep(60) or ("line %03d"):format(i)
end
local committed = vim.deepcopy(lines)
for i = 1, #committed, 3 do
    committed[i] = committed[i] .. " changed"
end
h.repo(lines, committed)
vim.cmd.edit("file.txt")
local file = vim.api.nvim_get_current_buf()

vim.o.statuscolumn = ""
vim.o.number = true
redraw("redraw, plain numbers")
require("alex.native.statuscolumn")
redraw("redraw, statuscolumn")
require("review").setup({ view = "all" })
require("review").start("dev")
-- Without the panel it opens.
vim.cmd("only")
vim.api.nvim_set_current_buf(file)
assert(vim.wo.statuscolumn ~= "" and vim.b.review_attached ~= false)
redraw("redraw, statuscolumn in a review")
bench.finish()
