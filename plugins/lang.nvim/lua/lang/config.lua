local defaults = {
    -- The client to format a filetype with and whether asynchronously, like { kotlin = { client = "efm", async = true } }.
    -- Other filetypes format with every client, synchronously.
    format_clients = {},
}

return require("shared.plugin").config(defaults)
