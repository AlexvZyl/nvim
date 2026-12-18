# review.nvim: E36 in the thread view

Neovim 0.13.0, review.nvim with forge threads (glab), on a PR where a commented file was added and then deleted on
the branch.

From the thread view over the file's empty buffer, toggling the panel and moving the cursor stopped the threads:

```
review.nvim threads stopped, :Review resumes:
.../review/ui/threads/session.lua:263: Vim:E36: Not enough room
```

Line 263 is `vim.api.nvim_win_set_buf(self.winid, buf)` in `Session:mount`, on the thread's 1-row float.

Such files now open read-only as git has them, not as an empty buffer, so this path is gone.

Not reproduced: headless runs with the real config and the mock forge, over the empty buffer and the read-only one,
at 50 and 12 lines, toggling the panel before and with the thread open, then `j`/`k`/`<C-d>`/`G`/`gg`/`<C-u>`.
Ruled out: a winbar on the float (floats only take a global one, which the config does not set, and winbar.nvim
skips floats), window options restored from another window, and splitting from the float.

If it comes back: note the window layout and keys, and harden `Session:mount` to close the one thread on E36 rather
than stopping all threads.
