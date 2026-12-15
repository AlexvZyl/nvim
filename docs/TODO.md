# TODO

## Neovim 0.13 migration

What's left from moving to the built-ins of Neovim 0.10 to 0.13.

- [ ] ui.nvim: check in a real UI whether the `cmdline_hide` patch, which holds back the cmdline buffer's cursor and
  lines, is still needed with 0.13's ui2. Tests can't tell.
- [ ] statusline.nvim: discuss the running progress in the statusline (d99a8fd): whether to have it, where it sits
  and how it reads, as `vim.ui.progress_status()` gives `40%(1)` and shows `0%` for spinners without a percent.
- [ ] pack.nvim: the window width test expects 30% wide, but the default is now 65 columns. Decide which is right.
- [ ] alex.nvim: `after/ftplugin/man.lua` sets `'statuscolumn'` and `'relativenumber'` with `vim.opt`, so a man page
  changes them for every window, not only its own.
- [ ] alex.nvim: the statuscolumn hides the `:` that 0.13's cmdwin (`q:`) shows through `'statuscolumn'`.
- [ ] alex.nvim: keep `gh`, `RR`, `ca` and `<C-\>` for LSP, or move to Neovim's `K`, `grn`, `gra` and `<C-S>`.
- [ ] alex.nvim: pick from the newer features: LSP folding, linked editing and document colours, `an`/`in`/`]N` and
  `v_al`/`v_il` selection, `'scrolloffpad'`, `virtual_lines.overflow`, `:restart`, `:bcd`, `:detach!`, `:Undotree`.

## review.nvim

- [x] Review against a commit SHA, not only a ref.
- [ ] Re-review `Buffer`.
- [ ] Local changes to a reviewed file don't bring it back to the panel. `session.review` saves the HEAD blob hash and
  `needs_review` compares against HEAD, so uncommitted edits never count, and untracked files save `""` and never
  come back. Fix: save the hash of the file on disk instead, from `git hash-object --stdin-paths` for files that
  differ from HEAD or are untracked, written with `-w` so the since_review view can read it. Committing exactly what
  was reviewed then keeps it reviewed. Check `render.review_changed`, which compares against `head_hashes`.
- [ ] Pull request threads: GitHub (gh) and GitLab (glab) integrations, then commenting and replying.
- [ ] Threads once the diff changed: outdated threads only say so and sit at what replaced their line. Decide
  whether outdated follows the forge, whether local edits say "changed locally", whether outdated threads show the
  code they were on, and whether the panel counts them apart.
- [ ] opencode and Claude as integrations, to talk to agents from threads.
- [ ] Starting a review: how to tell which integration to use, like from the remote's host, and how to find the
  branch's existing pull or merge request.
- [ ] Threads, open from the editing UI work:
  - [x] Starting a thread on a line without one.
  - [x] Stepping into a thread under the last line.
  - [ ] Stepping in when typing fast. `vim.on_key` can catch each j and k and discard it, but must tell them from
    counts and keys like `fj` or `gj`.
  - [x] Long draft lines wrap in the thread but not in the reply or edit float.
  - [ ] Unverified: the thread rail shifting a cell after switching tmux windows.
  - [x] Real integrations need `edit` and `delete` like the mock's, besides `threads` and `reply`.
  - [x] Comments on a whole file have no line, which would stop the threads. They are skipped.
  - [ ] Threads on a range of lines: `comment()` from visual mode starts one over the selection, under its last line.
    Store a `start_line` on the HEAD side, in the id too, and send it: GitLab's `position.line_range` with a
    `line_code` for each end, GitHub's `startLine`, and the mock's. Read it back when loading, and highlight the
    range while the thread is open.
- [ ] Draw and highlight only the deleted lines near the view. Every one is drawn up front, which on a 6000-line file
  with 900 deleted lines takes 235ms to attach, 175ms after a substitute over the file and 33ms per sideways scroll.
  Most of it is treesitter and setting the marks; joining spaces into chunks cut them 30% but saved only 2ms.
  Off-screen marks need their height so scrolling stays right.
- [ ] The first file opened in a review is very slow. Find what the first attach does once, like loading modules,
  starting git's reader or treesitter, and benchmark it.
- [ ] Fallbacks for the icons without a Nerd Font, like plain characters, and how to tell when one is missing:
  an option, or checking the font.
- [ ] Highlights that set a look instead of linking, against the rule in AGENTS.md: the thread groups derived in
  `config.lua` (the text, headers, statuses and rails on the threads' background), the `*CursorNr` and
  `*DeleteBackground` groups, `ReviewPanelDeleted`'s strikethrough, the preview float's, and diagnostics combined
  with a changed line's background. Most join one group's colour with another's background, which a link cannot,
  so decide which to link and which to leave to default.nvim.
- [ ] Find what holds the extra ~0.5 MB of Lua memory compared with before the redesign.
- [ ] Look into reorganizing the layout: maybe everything into `ui` and `data`, instead of splitting on feature
  like `forge`.

## lang.nvim

- [ ] Use `'completepopup'` for the docs border once neovim/neovim#40943 is in.
  The completion docs window is a native float that `'pumborder'`, `'previewpopup'` and `'winborder'` don't reach,
  so `completion.lua` borders it by wrapping `nvim__complete_set` and on `CompleteChanged`. The PR ports Vim's
  option (height, width, border, align, and highlight from #42686), fixing neovim/neovim#38248. Then replace the
  hack with `vim.opt.completepopup = "border:rounded"`.

- [ ] Format on save with `async = true`, like kotlin with efm, still lands after the write and leaves the buffer
  modified, now that it runs on BufWritePre.

## winbar.nvim

- [ ] Lines set by the API in a buffer that is not current fire no OptionSet for `modified` in 0.13, so the mark in
  its window waits for the next event.

## alex.nvim

- [ ] Has no tests, so the long session loop skips it.

## Benchmarks

- [ ] Alternate the two sides run by run instead of reusing cached results.
- [ ] Report time waiting for git separately.

## Repo

- [ ] Look into why agent usage sometimes climbs fast, like from long test and bench outputs read in full.
- [ ] Tests should read values from the plugin's config where it applies, like icons, widths and characters, instead
  of hard-coding them, so changing a default doesn't break them.

- [x] Add an AGENTS.md in the root, without a CLAUDE.md.
- [x] Add a disclaimer to the plugins.
- [x] Find a better way to load the plugins from the config.
- [x] Move the language configuration into a plugin.
- [ ] Revisit how other people install the plugins.
