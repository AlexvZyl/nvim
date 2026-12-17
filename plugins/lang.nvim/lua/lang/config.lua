local defaults = {
    -- The client to format a filetype with and whether asynchronously, like { kotlin = { client = "efm", async = true } }.
    -- Other filetypes format with every client, synchronously.
    format_clients = {},
    -- A spinning message while slow LSP requests wait, once they took the delay in milliseconds. Methods shown, with
    -- what to say while waiting and once done.
    progress = {
        enabled = true,
        delay = 300,
        methods = {
            ["textDocument/rename"] = { "Renaming", "Renamed" },
            ["textDocument/references"] = { "References", "Found references" },
            ["textDocument/implementation"] = { "Implementations", "Found implementations" },
            ["textDocument/codeAction"] = { "Code actions", "Got code actions" },
            ["textDocument/formatting"] = { "Formatting", "Formatted" },
            ["workspace/executeCommand"] = { "Running", "Ran" },
        },
    },
}

return require("shared.plugin").config(defaults)
