local defaults = {
    -- { enabled = function, icon = string }, shown on the right, highlighted by whether enabled. Or { separator = string }
    -- between them.
    toggles = {},
}

return require("shared.plugin").config(defaults)
