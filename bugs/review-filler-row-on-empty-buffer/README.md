# review.nvim: a `╱` row above line 1 of an unrelated buffer

Neovim 0.13.0. With the review panel open, an empty `[No Name]` buffer in the viewed window showed one row of `╱`
above line 1. It appeared after the diffs changed in the background.

`╱` is `fillchars` `diff:` (`alex/options.lua`). Neovim draws a window's `topfill` rows with it when no virtual
lines are there to fill them.

## Cause (likely)

`show_top_header` (`lua/review/ui/panel.lua:295`) sets `topfill = 1` when `topline == 1 and topfill == 0`, so the
panel's first directory header shows. The `CursorMoved`/`WinScrolled` autocmd in `create_buffer` calls it on
window `0`:

```lua
show_top_header(0, buf == viewed_bufnr and viewed_rows or rows)
```

A buffer-local `WinScrolled` fires when a window showing the buffer scrolls, but window `0` is the current window,
not the one that scrolled (`:h WinScrolled`, the window id is in `<amatch>`). A background reload redraws the panel,
which can scroll it while the cursor is in the viewed window. Then `topfill = 1` is set on the `[No Name]` window,
which has nothing above line 1, so Neovim draws one filler row there.

Bare repro of the drawing:

```sh
nvim --clean -c 'set fillchars=diff:╱' -c 'lua vim.fn.winrestview({ topline = 1, topfill = 1 })'
```

## Ruled out

`virt_lines_above` marks removed from line 1 also leave a stale `topfill`, drawn as `╱` (seen in bare Neovim), but
review's `draw_deleted_lines` and its watch reload clear it in a test. One row also matches the `topfill = 1` above,
not a count of deleted lines.

## Proposed fix

- Use the scrolled window: `show_top_header(tonumber(args.match), ...)` for `WinScrolled`, and the current window
  only for `CursorMoved`.
- Make `show_top_header` check that the window shows the panel's buffer and that line 1 has virtual lines above it
  (`nvim_win_text_height(win, { start_row = 0, end_row = 0 }).fill > 0`) before setting `topfill`.
- Test: a panel redraw while the cursor is in an empty buffer leaves that window's `topfill` at 0.
