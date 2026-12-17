local defaults = {
    -- Milliseconds a message stays.
    timeout = 4000,
    cmdline = {
        -- A share of the editor width, or columns when 1 or more, at most up to the right edge.
        width = 0.3,
        -- Columns from the left the cmdline starts at, or a function giving them. Centered when nil.
        offset = nil,
        -- Shown instead of each prompt character, or false to keep it.
        icons = {
            [":"] = "\u{eb70}",
            ["/"] = "\u{eb6e}",
            ["?"] = "\u{eb71}",
        },
        -- Shown instead of an input prompt's text, keyed by the text without trailing whitespace. Trailing spaces
        -- in the icon are kept as padding before the input.
        prompts = {
            ["New Name:"] = "\u{f040}  ",
        },
    },
    -- Gives the separator cell next to a winbar its background, with a float over it.
    winbar_separator = false,
    -- Closing a float you are in returns to the window you entered it from, not the first window.
    float_return = true,
    -- Hides undo and redo messages.
    hide_undo = true,
}

return require("shared.plugin").config(defaults)
