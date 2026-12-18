# statusline.nvim

A minimal global statusline.

## Setup

```lua
require("statusline").setup({
    -- On the right: { enabled = function, icon = string }, highlighted by whether enabled, or { separator = string }.
    toggles = {},
    -- false: none. "counts": each severity's sign and count. "clients": each client's name in the colour of its worst
    -- diagnostic.
    diagnostics = false,
    -- Running progress messages with a spinner, instead of Neovim's progress bar in the terminal.
    progress = true,
    -- Running progress messages in the cmdline too. Off drops progress:c from 'messagesopt'; results still show.
    progress_messages = true,
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("statusline").setup(opts)` | Sets the statusline. |
| - | `require("statusline").render()` | The statusline string. |
| - | `require("statusline").mode_width()` | The columns of the mode on the left. |
| - | `require("statusline").refresh()` | Redraws the statusline. |
