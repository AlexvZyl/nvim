# number_hl_group leaks onto the line after partly scrolled virt_lines

Neovim 0.12.6.

When a line's `virt_lines` (below) are partly scrolled off the top (`topfill` > 0), the next real line's number column
gets the previous line's `number_hl_group`.

## Repro

```sh
nvim --clean -c 'luafile repro.lua'
```

## Expected

Only line 5's rows are green: its virt lines `virt 3` to `virt 5` (since #32400), and line 5 itself, scrolled off.

## Actual

Line 6's number is green too. With `topfill = 0`, or line 5 on screen, line 6 is right.

## Cause

`get_line_number_attr` in `src/nvim/drawline.c` treats a row as the previous line's virt_lines when
`n_virt_lines - filler_todo < n_virt_below`. On the top line, `n_virt_lines` is clamped to `w_topfill` but
`n_virt_below` is not, so the real line falls inside that range. Master adjusts `n_virt_below` by `virt_below_skip`
there, which looks like the fix (untested).
