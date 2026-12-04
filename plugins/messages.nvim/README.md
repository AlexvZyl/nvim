# messages.nvim

Messages above the statusline and the cmdline over it.

## Setup

```lua
require("messages").setup({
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
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("messages").setup(opts)` | Hides the cmdline and shows messages and the cmdline with ui2. |
