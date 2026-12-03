# lang.nvim

Diagnostics, formatting, completion and treesitter, all on the built-in LSP client.

## Setup

```lua
require("lang").setup({
    -- The client to format a filetype with, like { kotlin = { client = "efm", async = true } }, else every client.
    format_clients = {},
    -- Seconds a format may take before it is dropped.
    format_timeout = 2,
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("lang").setup(opts)` | Sets up diagnostics, completion, treesitter and formatting. |
| - | `require("lang").toggle_virtual_diagnostics()` | Shows diagnostics as virtual lines instead of underlines. |
| - | `require("lang").virtual_diagnostics_enabled` | Whether diagnostics show as virtual lines. |
| - | `require("lang").toggle_format_on_save()` | Formats buffers when written. |
| - | `require("lang").format_on_save_enabled` | Whether buffers format when written. |
| - | `require("lang").format_buffer()` | Trims trailing whitespace, then formats with the LSP or the filetype's formatter. |
| - | `require("lang").open_diagnostics_float()` | Opens the diagnostics of the line. |
| - | `require("lang").next_diagnostic()` / `prev_diagnostic()` | Jumps to a diagnostic, opening its float. |
| - | `require("lang").next_error()` / `prev_error()` | Jumps to an error, opening its float. |
| `:LangInfo` | `require("lang").info()` | Shows the clients, formatters and parsers of the buffer. |
