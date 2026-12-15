vim.lsp.commands = vim.lsp.commands or {}
vim.lsp.commands["editor.action.triggerParameterHints"] = function()
    vim.lsp.buf.signature_help()
end

-- These LSPs use the configs provided by `nvim-lspconfig`.
vim.lsp.enable({
    "cssls",
    "nixd",
    "bashls",
    "pyright",
    "rust_analyzer",
    "yamlls",
    "gopls",
    "terraformls",
    "buf_ls",
    "clangd",
    "ts_ls",
    "cmake",
    "dockerls",
    "docker_language_server",
    "html",
    "jsonls",
    "lua_ls",
    "docker_compose_language_service",
    "zls",
    "kotlin_lsp",
    "efm",
    "gdscript",
    "sqlls",
})

-- Override some of the configs.

vim.lsp.config("cmake", { root_markers = { "CMakeLists.txt" } })

vim.lsp.config("bashls", {
    settings = {
        bashIde = {
            shellcheckArguments = { "-x" },
        },
    },
})

vim.lsp.config("lua_ls", {
    settings = {
        Lua = {
            completion = {
                callSnippet = "Replace",
            },
        },
    },
})

vim.lsp.config("kotlin_lsp", {
    cmd = { vim.fn.expand("$HOME/.local/opt/kotlin-lsp/bin/intellij-server"), "--stdio" },
    root_markers = { ".git" },
})

vim.lsp.config("efm", {
    cmd = { "efm-langserver", "-loglevel", "1" },
    filetypes = { "kotlin", "rust" },
    init_options = { documentFormatting = true, documentRangeFormatting = true },
    settings = {
        rootMarkers = { ".git/" },
        lintDebounce = "500ms",
        languages = {
            kotlin = {
                -- {
                --     formatCommand = "ktlint --format --stdin --log-level=none",
                --     formatStdin = true,
                -- },
                -- {
                --     lintCommand = "ktlint --reporter=plain --stdin",
                --     lintStdin = true,
                --     lintFormats = { "%f:%l:%c: %m" },
                --     lintSource = "ktlint",
                --     lintAfterOpen = true,
                -- },
                {
                    lintCommand = "detekt --input ${INPUT} $([ -f detekt.yml ] && echo --config detekt.yml --build-upon-default-config)",
                    lintStdin = false,
                    lintFormats = { "%f:%l:%c: %t%*[^:]: %m" },
                    lintSource = "detekt",
                    lintAfterOpen = true,
                    rootMarkers = { "detekt.yml", ".git/" },
                },
            },
            rust = {
                {
                    lintCommand = "cargo clippy --message-format=short --quiet",
                    lintStdin = false,
                    lintFormats = { "%f:%l:%c: %t%*[^:]: %m" },
                    lintSource = "clippy",
                    lintAfterOpen = true,
                    rootMarkers = { "Cargo.toml", ".git/" },
                },
            },
        },
    },
})
