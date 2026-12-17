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

-- A full redraw of a window of 50 rows, which draws the column on every row.
vim.o.lines, vim.o.columns = 52, 120
local function redraw(name)
    bench.run(name, 500, function()
        vim.cmd("redraw!")
    end, "us")
end

-- Every 3rd line changed, and every 5th long enough to wrap twice.
local lines = {}
for i = 1, 200 do
    lines[i] = i % 5 == 0 and ("word "):rep(60) or "line " .. i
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
redraw("redraw without the column")
require("alex.native.statuscolumn")
redraw("redraw")
require("review").setup({ view = "all" })
require("review").start("dev")
-- Without the panel it opens.
vim.cmd("only")
vim.api.nvim_set_current_buf(file)
assert(vim.wo.statuscolumn ~= "" and vim.b.review_attached ~= false)
redraw("redraw in a review")

-- Jumps from the middle of 2000 functions of 5 lines, each holding a table and a call.
local jump = require("alex.native.jump").jump
local source = {}
for i = 1, 2000 do
    vim.list_extend(
        source,
        { "local function f" .. i .. "()", "    local t = { 1 }", "    print(t)", "end", "" }
    )
end
vim.cmd("enew")
vim.bo.filetype = "lua"
vim.api.nvim_buf_set_lines(0, 0, -1, false, source)
vim.treesitter.get_parser():parse()
for _, case in ipairs({ { "jump next start", true, false }, { "jump previous end", false, true } }) do
    bench.run(case[1], 100, function()
        vim.api.nvim_win_set_cursor(0, { 5003, 4 })
        jump("function", case[2], case[3])
    end, "ms")
end
bench.finish()
