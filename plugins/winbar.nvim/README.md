# winbar.nvim

A winbar with the file's icon and name.

## Setup

```lua
require("winbar").setup({
    -- Filetypes left alone, like ones that set their own.
    exclude = {},
    -- By filetype or buftype, over the built-in ones: an icon, a name or function giving it, and hide_modified.
    bars = {},
    -- Gives the separator cell next to a winbar its background, with a float over it.
    separator = false,
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("winbar").setup(opts)` | Sets the winbar on every window. |
| - | `require("winbar").get_winbar()` | The winbar string of the current window. |
| - | `require("winbar").set_winbar()` | Updates the winbar of the current window. |
