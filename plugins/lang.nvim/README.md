# lang.nvim

Diagnostics, formatting, completion, treesitter and request progress for the built-in LSP client.

## Setup

```lua
require("lang").setup({
    -- The client to format a filetype with, like { kotlin = { client = "efm", async = true } }, else every client.
    format_clients = {},
    -- A spinning message while slow LSP requests wait, once they took the delay in milliseconds.
    progress = {
        enabled = true,
        delay = 300,
        -- What to say while waiting and once done, by method.
        methods = {
            ["textDocument/rename"] = { "Renaming", "Renamed" },
            ["textDocument/references"] = { "Finding references", "Found references" },
            ["textDocument/implementation"] = { "Finding implementations", "Found implementations" },
            ["textDocument/codeAction"] = { "Getting code actions", "Got code actions" },
            ["textDocument/formatting"] = { "Formatting", "Formatted" },
            ["workspace/executeCommand"] = { "Running the command", "Ran the command" },
        },
    },
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| - | `require("lang").setup(opts)` | Sets up diagnostics, completion, treesitter and formatting. |
| `:LspLog` | - | Opens the LSP log. |
| - | `require("lang").toggle_virtual_diagnostics()` | Shows diagnostics as virtual lines instead of underlines. |
| - | `require("lang").virtual_diagnostics_enabled` | Whether diagnostics show as virtual lines. |
| - | `require("lang").toggle_format_on_save()` | Formats buffers when written. |
| - | `require("lang").format_on_save_enabled` | Whether buffers format when written. |
| - | `require("lang").format_buffer()` | Trims trailing whitespace and formats with the LSP. |
| - | `require("lang").open_diagnostics_float()` | Opens the diagnostics of the line. |
| - | `require("lang").next_diagnostic()` / `prev_diagnostic()` | Jumps to a diagnostic, opening its float. |
| - | `require("lang").next_error()` / `prev_error()` | Jumps to an error, opening its float. |
