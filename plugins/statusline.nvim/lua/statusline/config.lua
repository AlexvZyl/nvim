local defaults = {
    -- { enabled = function, icon = string }, shown on the right, highlighted by whether enabled. Or { separator = string }
    -- between them.
    toggles = {},
    -- "counts", each severity's sign and count after the clients, or "clients", each client's name in the colour of
    -- its worst diagnostic.
    diagnostics = "counts",
}

return require("shared.plugin").config(defaults)
