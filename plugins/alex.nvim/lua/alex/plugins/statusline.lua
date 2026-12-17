require("statusline").setup({
    diagnostics = "clients",
    progress_messages = false,
    toggles = {
        { separator = "[ " },
        {
            enabled = function()
                return vim.o.relativenumber
            end,
            icon = " ",
        },
        { separator = "• " },
        {
            enabled = function()
                return package.loaded.lang ~= nil and require("lang").virtual_diagnostics_enabled
            end,
            icon = " ",
        },
        {
            enabled = function()
                return require("alex.plugins.no-neck-pain").enabled
            end,
            icon = " ",
        },
        {
            enabled = function()
                return package.loaded.lang ~= nil and require("lang").format_on_save_enabled
            end,
            icon = "󰉼 ",
        },
        { separator = "• " },
        {
            enabled = function()
                return package.loaded.review ~= nil and require("review").view() == "all"
            end,
            icon = " ",
        },
        {
            enabled = function()
                return package.loaded.review ~= nil and require("review").threads_shown()
            end,
            icon = "󰅺 ",
        },
        { separator = "]" },
    },
})
