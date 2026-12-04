require("messages").setup({
    cmdline = {
        offset = function()
            return require("statusline").mode_width()
        end,
    },
})
