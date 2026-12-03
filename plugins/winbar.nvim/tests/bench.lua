-- nvim --clean --headless -c "luafile tests/bench.lua", with FILTER=text to run the benchmarks with it in their name.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
vim.opt.rtp:prepend(root .. "/../shared.nvim")
package.path = root .. "/?.lua;" .. package.path
package.preload["nvim-web-devicons"] = function()
    return {
        get_icon_by_filetype = function()
            return "i"
        end,
    }
end
local function edit(name)
    local path = vim.fn.tempname() .. "/dir/" .. name
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ "a" }, path)
    vim.cmd.edit(path)
end

-- At startup, in a new process each.
local cold = require("shared.bench").cold
cold("startup", 20, function()
    require("winbar").setup({ exclude = { "excluded" } })
end)
-- The first file opened after startup, after another without it so what Neovim does the first time is done.
cold("first file", 20, function()
    edit("file.lua")
    vim.cmd.redraw()
end, function()
    edit("other.lua")
    vim.cmd.redraw()
    require("winbar").setup({ exclude = { "excluded" } })
end)

require("winbar").setup({ exclude = { "excluded" } })
local winbar = require("winbar")

local function bench(name, count, fn)
    require("shared.bench").run(name, count, fn, "us")
end

-- Each buffer kind the bar draws differently, set up then measured on its own.
local kinds = {
    {
        name = "file",
        setup = function()
            edit("file.lua")
        end,
    },
    {
        name = "readonly",
        setup = function()
            edit("readonly.lua")
            vim.bo.readonly = true
        end,
    },
    { name = "unnamed", setup = vim.cmd.enew },
    {
        name = "help",
        setup = function()
            vim.cmd.enew()
            vim.bo.filetype = "help"
        end,
    },
    {
        name = "oil",
        setup = function()
            vim.cmd.enew()
            vim.bo.filetype = "oil"
            vim.api.nvim_buf_set_name(0, "oil:///tmp/dir/")
        end,
    },
}
for _, kind in ipairs(kinds) do
    kind.setup()
    bench("get " .. kind.name, 5000, winbar.get_winbar)
end

-- Typing: every edit that changes whether the buffer is modified, and the redraw after.
edit("typed.lua")
bench("edit", 2000, function()
    vim.bo.modified = not vim.bo.modified
    vim.cmd.redraw()
end)
-- Moving between windows sets the bar of each window entered, in a grid of six.
vim.cmd("vsplit | split | vsplit | split | vsplit")
bench("switch", 2000, function()
    vim.cmd("wincmd w")
end)
vim.cmd.only()
vim.bo.filetype = "excluded"
bench("set excluded", 5000, winbar.set_winbar)

vim.cmd.enew()
vim.cmd.terminal()
bench("get terminal", 5000, winbar.get_winbar)

vim.api.nvim_open_win(
    vim.api.nvim_create_buf(false, true),
    true,
    { relative = "editor", row = 1, col = 1, width = 20, height = 5 }
)
bench("set float", 5000, winbar.set_winbar)
require("shared.bench").finish()
