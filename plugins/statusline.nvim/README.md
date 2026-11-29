# statusline.nvim

A minimal global statusline.

## Setup

```lua
require("statusline").setup({
    -- On the right: { enabled = function, icon = string }, highlighted by whether enabled, or { separator = string }.
    toggles = {},
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("statusline").setup(opts)` | Sets the statusline. |
| - | `require("statusline").render()` | The statusline string. |
| - | `require("statusline").refresh()` | Redraws the statusline. |
