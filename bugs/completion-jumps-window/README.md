# Accepting a completion moves the cursor to another window

Two windows side by side, cursor in the right one. Open the completion menu, accept an item, and the cursor ends up
in the left window. Seen in review mode, each window with its own buffer, the review panel maybe open.

## Status

Reproduced, though not yet from accepting a completion alone. In the full config with lua_ls, `b.lua | a.lua`,
cursor in the right window:

    G O M.foobaz( <C-\> <C-\> <C-n> <Tab> <CR> q

`<C-\>` twice focuses the signature float (on purpose), `<C-n>` opens Telescope buffers from it, picking returns to
the float, and `q` closes the float into the left window.

## Cause

Closing the current float goes to the previous window, else the first one. Any window opened and closed while in
the float leaves the previous window invalid, so closing the float lands in the top-left window. Shown in
`nvim --clean`:

    vim.cmd("vsplit | wincmd l")
    local float = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true,
        { relative = "cursor", row = 1, col = 0, width = 10, height = 2 })
    local temp = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true,
        { relative = "editor", row = 0, col = 0, width = 5, height = 1 })
    vim.api.nvim_win_close(temp, true)
    vim.api.nvim_win_close(float, true) -- now in window 1, not the right one

Leaving the float with `q`, `:q` or the close events (`util.lua` `close_preview_window`) all go through this.

## Not reproduced

These kept the cursor in the right window: accepting with `<CR>` and `<C-y>`, snippet `<Tab>` jumps, `<C-\>`
before, during and after completion, same file or different files in the two windows, cursor in the left window.

## Open

- What opens and closes a window in review mode while the signature float is focused: the review panel,
  `shared.plugin.no_splits` (`shared/plugin.lua:66-89`, closes new windows and sets the current one) or a picker.
- Fix: remember the source window when the signature float takes focus, and go back to it when the float closes.
