# Accepting a completion moves the cursor to another window

Two windows side by side, cursor in the right one. Open the completion menu, accept an item, and the cursor ends up
in the left window.

## Status

Not reproduced yet. These all kept the cursor in the right window, accepting with `<CR>`, `<C-y>` and a mouse click:

- `nvim --clean` with a `completefunc`, with and without `'previewpopup'` and the info-window border patch in
  `lang/completion.lua`.
- The full config with lua_ls, different files in the two windows, with no-neck-pain on and off.

## Suspects

1. **Signature help takes focus (seen).** lua_ls items carry the command `editor.action.triggerParameterHints`,
   which `alex/native/lsp.lua` maps to `vim.lsp.buf.signature_help()`. If a signature float is already open and the
   menu is gone, `open_floating_preview` (`runtime/lua/vim/lsp/util.lua:1608-1617`) focuses that float and runs
   `stopinsert`. Reproduced: calling the command twice after `M.foobar(` left the cursor in the float, in normal mode.
   This moves the cursor into a float, though, not into the left window.
2. **Same buffer in both windows.** `_show_document` with `reuse_win` (`util.lua:949`) takes
   `win_findbuf(buf)[1]`, which is the left window when both windows show the buffer. Only `window/showDocument`
   and the goto calls with `reuse_win` reach it, which a completion command could trigger.
3. **`shared.plugin.no_splits`** (`shared/plugin.lua:66-89`) closes a new window and calls `nvim_set_current_win`
   on the guarded one. It only runs for the pack and review windows, so it matters only if one was open.

## Needed to reproduce

- The filetype and language server.
- Whether both windows show the same file.
- The key used to accept the item.
- Whether no-neck-pain, a review session or the pack view was open.

Once it reproduces, log `WinEnter` with `debug.traceback()` to find who moves the cursor.
