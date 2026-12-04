require("ui").setup({
    cmdline = {
        offset = function()
            return require("statusline").mode_width() + 2
        end,
    },
    winbar_separator = true,
})
