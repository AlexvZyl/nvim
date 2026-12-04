require("ui").setup({
    cmdline = {
        offset = function()
            return require("statusline").mode_width()
        end,
    },
    winbar_separator = true,
})
