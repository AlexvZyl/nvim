# ui.nvim

Minor tweaks and improvements to Neovim's UI.

## Setup

```lua
require("ui").setup({
    -- Milliseconds a message stays.
    timeout = 4000,
    cmdline = {
        -- A share of the editor width, or columns when above 1, at most up to the right edge.
        width = 0.5,
        -- Columns from the left the cmdline starts at, or a function giving them.
        offset = 0,
        -- Columns before and after the text.
        padding = { left = 2, right = 2 },
        -- Shown instead of each prompt character, or false to keep it.
        icons = {
            [":"] = "\u{eb70}",
            ["/"] = "\u{eb6e}",
            ["?"] = "\u{eb71}",
        },
    },
    -- Gives the separator cell next to a winbar its background, with a float over it.
    winbar_separator = false,
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("ui").setup(opts)` | Configures ui2 messages and cmdline, and optional UI tweaks. |
