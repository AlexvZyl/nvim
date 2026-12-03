local C = require("alex.utils.chars")

-- Important to place this before loading plugins.
vim.g.mapleader = " "

vim.opt.winborder = "rounded"

-- Not the first writable runtimepath directory, which is the root of the config.
vim.opt.spellfile = require("alexvzyl").path("alex") .. "/spell/en.utf-8.add"

vim.opt.showmode = false
vim.opt.mouse = ""
vim.opt.hlsearch = true
vim.opt.fixeol = true

vim.opt.swapfile = false
vim.opt.autowrite = false
vim.opt.autoread = true

vim.opt.clipboard:append("unnamedplus")

vim.opt.ignorecase = true
vim.opt.smartcase = true

vim.opt.tabstop = 4
vim.opt.softtabstop = 4
vim.opt.shiftwidth = 4
vim.opt.textwidth = 0

vim.opt.expandtab = true
vim.opt.autoindent = true
vim.opt.smartindent = true
vim.opt.wrap = false
vim.opt.showtabline = 0

vim.opt.inccommand = "nosplit"
vim.opt.showmode = false
vim.opt.showcmd = false

vim.opt.cmdheight = 1
vim.g.VM_set_statusline = 0
vim.g.qf_disable_statusline = 1
vim.g.VM_silent_exit = 1

vim.opt.fillchars = {
    eob = " ",
    diff = "╱",
    vert = C.middle_heavy,
    vertleft = C.middle_heavy,
    vertright = C.middle_heavy,
    verthoriz = C.middle_heavy,
    horiz = C.bottom_thin,
    horizup = C.bottom_right_thin,
}

-- Cursor
vim.opt.cursorline = true
vim.opt.cursorlineopt = "number"

-- Windows
vim.opt.winblend = 0
vim.opt.pumblend = 0
vim.opt.pumheight = 10

vim.cmd("filetype plugin indent on")

-- For diffs.
vim.cmd("packadd nvim.difftool")
