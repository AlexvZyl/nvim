local char = "┆"

-- Before ibl's own ColorScheme handler, which errors on groups a colorscheme did not define.
local function link_fallbacks()
    require("shared.plugin").link({
        IndentBlanklineChar = "IblIndent",
        IndentBlanklineContextChar = "IblScope",
    })
end
link_fallbacks()
vim.api.nvim_create_autocmd("ColorScheme", { callback = link_fallbacks })

require("ibl").setup({
    exclude = {
        filetypes = { "help", "markdown", "lazy" },
    },
    scope = {
        enabled = true,
        show_start = false,
        show_end = false,
        -- char = { context_char },
        char = { char },
        highlight = { "IndentBlanklineContextChar", "IndentBlanklineContextChar" },
    },
    indent = {
        char = { char },
        highlight = { "IndentBlanklineChar", "IndentBlanklineChar" },
    },
})
