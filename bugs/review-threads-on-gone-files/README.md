# review.nvim: threads on files gone from the branch

Neovim 0.13.0, review.nvim with forge threads (glab).

Two bugs seen on a PR where a commented file (`workflow/WithdrawalRecovery.kt`) was added and then deleted on the
branch, so it is not in the diff.

## 1. Threads on a file that no longer exists show over an empty buffer

`forge.open` (`lua/review/forge/init.lua`) runs `:edit` on the thread's cwd path. With the file gone, that is a
new empty buffer, and `locate.line_in` clamps every thread to line 1, so they stack under a `╱` filler row.

Related: threads on deleted files that are in the panel do not render at all. Their `review://` buffers have
`buftype=nofile`, so `locate.repo_path_of` returns nil and `marks.threads_by_line` finds no threads.

Proposed fix: open a read-only `review://` buffer with the file at the thread's commit (or the merge base), by
reusing `deleted.open` with a revision. Make `repo_path_of` read `review://` names, like `deleted.repo_path`.
Threads then sit on their old lines, and reply and resolve work.

To decide: show the file at the thread's commit (the code the comment was on) or at the merge base. A file added
and deleted on the branch has no merge base version, so the thread's commit covers more.

## 2. E36 after toggling the panel from the thread view

In the empty buffer from bug 1, with a thread open: toggle the panel and move the cursor, and the threads stop:

```
review.nvim threads stopped, :Review resumes:
.../review/ui/threads/session.lua:263: Vim:E36: Not enough room
```

Line 263 is `vim.api.nvim_win_set_buf(self.winid, buf)` in `Session:mount`, on the thread's 1-row float. The only way
found to get E36 there is a winbar on the float. Floats only take one from a global `winbar`, which the real config does not set,
and `nvim_win_set_buf` makes the float current for `BufWinEnter`, so winbar.nvim skips it.

Not reproduced yet: headless runs of the panel toggle plus `j`/`k`/`<C-d>`/`G` on such a buffer (with and without a
thread open, and with a winbar autocmd) all passed. Needs the real session.

Lead: harden `Session:mount`, by setting `winbar = ""` in `window_options` or by treating E36 there as closing the
thread rather than stopping all threads.
