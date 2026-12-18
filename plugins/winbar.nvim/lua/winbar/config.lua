local defaults = {
    -- Filetypes left alone, like ones that set their own.
    exclude = {},
    -- By filetype or buftype: an icon, a name or function giving it, and hide_modified.
    bars = require("winbar.bars"),
    -- Statusline formats for each side of the current window, escaping their own %.
    left_part = function()
        return require("winbar").file_part()
    end,
    right_part = function()
        local diagnostics = require("winbar").diagnostics_part()
        return diagnostics == "" and "" or diagnostics .. " "
    end,
    -- "Event pattern"s that redraw the parts, or nil for each redraw. Nil unless given with custom parts.
    events = {
        "BufWritePost",
        "BufFilePost",
        "TermOpen",
        "BufReadPost",
        "FileType",
        "DiagnosticChanged",
        "OptionSet modified",
        "OptionSet readonly",
    },
}

return require("shared.plugin").config(defaults)
