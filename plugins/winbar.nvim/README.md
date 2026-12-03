# winbar.nvim

A winbar with the file's icon and name.

## Setup

```lua
require("winbar").setup({
    -- Filetypes left alone, like ones that set their own.
    exclude = {},
    -- By filetype or buftype, over the built-in ones: an icon, a name or function giving it, and hide_modified.
    bars = {},
    -- Shown after the name while the buffer has unsaved changes.
    modified_icon = "●",
    -- Shown after the name in read-only buffers.
    readonly_icon = "",
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("winbar").setup(opts)` | Sets the winbar on every window. |
| - | `require("winbar").get_winbar()` | The winbar string of the current window. |
| - | `require("winbar").set_winbar()` | Updates the winbar of the current window. |
| - | `require("winbar").refresh()` | Redraws every window's winbar. |
| `:WinbarToggle` | `require("winbar").toggle()` | Shows or hides the winbar everywhere. |
