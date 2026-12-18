# winbar.nvim

A minimal local winbar.

## Setup

```lua
require("winbar").setup({
    -- Filetypes left alone, like ones that set their own.
    exclude = {},
    -- By filetype or buftype, over the built-in ones: an icon, a name or function giving it, and hide_modified.
    bars = {},
    -- Statusline formats for each side of the current window, escaping their own %.
    left_part = require("winbar").file_part,
    right_part = function()
        local diagnostics = require("winbar").diagnostics_part()
        return diagnostics == "" and "" or diagnostics .. " "
    end,
    -- "Event pattern"s that redraw the parts, or nil for each redraw. Nil unless given with custom parts.
    events = {
        "BufWritePost", "BufFilePost", "TermOpen", "BufReadPost", "FileType",
        "DiagnosticChanged", "OptionSet modified", "OptionSet readonly",
    },
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("winbar").setup(opts)` | Sets the winbar on every window. |
| - | `require("winbar").get_winbar()` | The winbar string of the current window. |
| - | `require("winbar").set_winbar()` | Updates the winbar of the current window. |
| - | `require("winbar").file_part()` | The file's icon, name and state, or its filetype's bar. |
| - | `require("winbar").diagnostics_part()` | The buffer's diagnostic counts. |
