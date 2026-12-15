-- nvim --clean --headless -c "luafile tests/run.lua", with FILTER=text to run the tests with it in their name.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(root .. "/../shared.nvim")
package.path = root .. "/?.lua;" .. package.path
vim.o.report, vim.o.showmode = 10000, false
vim.o.columns, vim.o.lines = 100, 30
-- vim.pack's plugins and lockfile in a temporary directory, so tests install real ones without touching the user's.
local data, stdpath = vim.fn.tempname(), vim.fn.stdpath
vim.fn.stdpath = function(what)
    return what == "data" and data or stdpath(what)
end
vim.go.packlockfile = data .. "/nvim-pack-lock.json"
require("pack").setup()

require("shared.test").run(root)
