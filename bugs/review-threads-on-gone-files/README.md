# review.nvim: threads on files gone from the branch

Neovim 0.13.0, review.nvim with forge threads (glab).

Three bugs seen on a PR where a commented file (`workflow/WithdrawalRecovery.kt`) was added and then deleted on the
branch, so it is not in the diff.

## 1. Threads on a file that no longer exists show over an empty buffer

`forge.open` (`lua/review/forge/init.lua`) runs `:edit` on the thread's cwd path. With the file gone, that is a
new empty buffer, and `locate.line_in` clamps every thread to line 1, so they stack under a `╱` filler row.

Related: threads on deleted files that are in the panel do not render at all. Their `review://` buffers have
`buftype=nofile`, so `locate.repo_path_of` returns nil and `marks.threads_by_line` finds no threads.

Proposed fix: open a read-only `review://` buffer with the file at the thread's commit (or the merge base), by
reusing `deleted.open` with a revision. Make `repo_path_of` read `review://` names, like `deleted.repo_path`.
Threads then sit on their old lines, and reply and resolve work.

To decide: show the file at the thread's commit (the code the comment was on) or at the merge base.

## 2. Opening a directory narrows the review to it

From the empty buffer, `<leader>e` (`edit %:p:h`) showed the panel with only the files under that directory, and
"Review complete".

Neovim 0.13's directory listing (`runtime/lua/nvim/dir/fs.lua`, `M.init`) runs `:bcd <dir>` in its buffer. That
fires `DirChanged` with `scope=buffer`, and review's `dir_changed` (`lua/review/init.lua`) refreshes against the
new cwd. Leaving the listing fires `DirChanged` (`scope=global`) back.

Repro, no review needed:

```sh
mkdir -p /tmp/d/a && touch /tmp/d/a/x && cd /tmp/d
nvim --clean --headless -c 'lua vim.api.nvim_create_autocmd("DirChanged",{callback=function() io.stdout:write(vim.v.event.scope.." "..vim.v.event.cwd.."\n") end})' \
  -c 'edit a/x' -c 'edit %:p:h' -c 'lua vim.defer_fn(function() vim.cmd("b#") vim.cmd("qa!") end, 300)'
```

Proposed fix: ignore `DirChanged` when `vim.v.event.scope == "buffer"`.

Worked around in alex.nvim (`alex/native/directory.lua`), which undoes the listing's `:bcd` without `DirChanged`.
review.nvim still reacts to `:bcd` from anything else.

## 3. E36 after toggling the panel from the thread view

In the empty buffer from bug 1, with a thread open: toggle the panel and move the cursor, and the threads stop:

```
review.nvim threads stopped, :Review resumes:
.../review/ui/threads/session.lua:263: Vim:E36: Not enough room
```

Line 263 is `vim.api.nvim_win_set_buf(self.winid, buf)` in `Session:mount`. The thread window is a 1-row float,
so something on buffer enter must need more room: E36 reproduces when a float of height 1 gets a `winbar`, as
winbar.nvim sets on `BufWinEnter`, but it skips floats when it is the current window. Possibly the panel toggle
leaves the current window elsewhere while `mount` runs from `place()` on `WinResized`/`WinScrolled`.

Not reproduced yet: headless runs of the panel toggle plus `j`/`k`/`<C-d>`/`G` on such a buffer (with and without a
thread open, and with a winbar autocmd) all passed. Needs the real config (winbar.nvim, no-neck-pain) and the real
window sizes.

Leads:
- winbar.nvim `set_winbar` checks `nvim_win_get_config(0)`, the current window, not the one the buffer entered.
  `nvim_win_set_buf` on a non-current float fires `BufWinEnter` with another window current.
- Harden `Session:mount`: set `winbar = ""` in `window_options`, or treat E36 there as closing the thread rather
  than stopping all threads.
