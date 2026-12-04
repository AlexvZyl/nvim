local defaults = {
    -- Filetypes left alone, like ones that set their own.
    exclude = {},
    -- By filetype or buftype: an icon, a name or function giving it, and hide_modified.
    bars = require("winbar.bars"),
    -- Gives the separator cell next to a winbar its background, with a float over it.
    separator = false,
}

return require("shared.plugin").config(defaults)
