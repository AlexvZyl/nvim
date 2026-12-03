# Threads UI Redesign — Option A (Inline Section Windows)

## Goal

Eliminate edit-emulation and state-duplication hacks by replacing the `View` (read-only mirror) <-> `Reply` (temporary input float) ping-pong with **one unified thread session** whose sections are **real Neovim buffers/windows** placed inline over the thread's `virt_lines`.

## Architecture

### 1. Data Model: Buffers as Single Source of Truth (`forge/drafts.lua`)

Each editable item in a thread has one persistent scratch buffer owned by `Drafts`:
- **Key:** `thread.id .. ":" .. (comment_index or "reply")`
- **Entry:** `{ buf = bufnr, original = string }` (`filetype = "markdown"`, `bufhidden = "hide"`, `modifiable = true`).
- **Initialization:** seed lines with `undolevels = -1`, then restore `undolevels` so the initial text is not an undo step.
- **State derivation (removes `drafts.replies`, `drafts.edits`, `Reply.body`, `keep()`, `drop()`):**
  - `text(thread, idx)` -> lines of `buf` if created, else `nil`.
  - `is_dirty(thread, idx)` -> `buf` exists and `text ~= original`.
  - `has_sendable_change(thread, idx)` -> `vim.trim(text) ~= vim.trim(original)` (for reply: `vim.trim(text) ~= ""`).
- **Post-send lifecycle:**
  - Reply / new thread sent -> drop buffer (undo no longer resurrects a sent reply).
  - Edit sent -> keep buffer, update `original = sent_body` (so `u` reverts to pre-save text and marks it dirty again).
  - Comment deleted -> drop its buffer and shift keys `> idx` down by 1 (preserving later comments' buffers and undo trees).

### 2. Rendering (`ui/threads/marks.lua`, `ui/threads/layout.lua`, `ui/threads/screen.lua`)

- **`virt_lines` renders all chrome and inactive sections:** gutter, rails, borders, headers, statuses, spinner, and non-focused comment bodies.
- **Selected indicator:** `layout.rail` receives `active = { section = idx_or_"reply" }` and draws `selected_icon` on row 1 of that section directly. Deletes `editable_namespace` and `rail_ends` scanning.
- **Height sync:** `layout.rail` receives `open_rows = session:rows()` for the active section and calls `fit_rows` so `virt_lines` reserves the exact wrapped screen-row height of the active window.
- **`layout.lua` removes:** `starts` row-to-byte tracking, `M.fit` cursor-offset logic, and `rail_ends`.
- **`screen.lua`:** unchanged (handles `row()`, `text_rows()`, `scroll_to()`, code-buffer `zz`/`zt`/`zb`).

### 3. Unified Thread Session (`ui/threads/session.lua` — replaces `view.lua` + `reply.lua`)

- **`state.open_thread`** replaces both `state.open_view` and `state.open_reply`.
- **Sections of a thread:** ordered list `{ { kind = "comment", index = 1..N, editable = (author == me) }, ..., { kind = "reply", index = nil, editable = true } }`.
- **Window:** one floating window at a time over the active section's text rectangle:
  - `relative = "editor"`, `col = win_screenpos(parent)[2] - 1 + text.col`, `width = math.max(text.width, 1)`, `style = "minimal"`, `border = "none"`, `zindex = 35`.
  - Window options: `wrap = true`, `linebreak = true`, `showbreak = "NONE"`, `breakindent = false`, `scrolloff = 0`, `winhighlight = "Normal:ReviewThreadText"` (or `ReviewThreadResolved`).
  - Editable section -> mounts `Drafts:buffer(thread, index)`.
  - Read-only section -> mounts ephemeral `modifiable = false`, `bufhidden = "wipe"`, `filetype = "markdown"` buffer with `comment.body`.
- **Placeholders:** `review_input_placeholder` extmark (`virt_text_pos = "overlay"` at `(0, 0)`):
  - Reply buffer with `text == ""` -> `"Reply"` (`ReviewThreadPlaceholder`).
  - Own comment buffer with `vim.trim(text) == ""` -> `"Deleted"` (`ReviewThreadPlaceholder`).
- **Clipping & scrolling:**
  - `place()` computes `first = screen.row(parent, line, text.row)` and clamps to `screen.text_rows(parent)`: `skipped = max(top - first, 0)`, `shown = min(rows, bottom - first + 1) - skipped`, `hide = shown < 1`.
  - `keep_cursor_shown()` scrolls `parent` via `screen.scroll_to` when the cursor's screen row (offset within the section via `nvim_win_text_height(winid, { start_row = 0, end_row = lnum - 1 })`) leaves `[top, bottom]`.
  - On `TextChanged`/`TextChangedI`: update placeholder, recompute `rows = nvim_win_text_height(winid, {}).all`, resize window if `grew`, and call `marks.mark_line(bufnr, line)` only when `grew` or `dirty`/`statuses` changed.
  - On section switch or close: call `marks.mark_line(bufnr, line)` so `virt_lines` reflects final text.
- **Window switching guard:** `self.switching = true` while swapping section windows prevents `WinLeave` from closing `state.open_thread`.

### 4. Keymaps & Navigation

Applied uniformly to every section window (eliminating mode drift between read-only and editable states):

| Key | Mode | Behavior |
|---|---|---|
| `j` / `<Down>` | `n` | Native motion inside buffer; on last line (`line(".") == line("$")`), focus next section (line 1), or next thread on same line, or code `line + 1`. |
| `k` / `<Up>` | `n` | Native motion inside buffer; on first line (`line(".") == 1`), focus prev section (last line), or prev thread on same line, or code `line`. |
| `<CR>` | `n` (and `i` if chat-style send is kept) | On editable section: send if `has_sendable_change`, else drop whitespace-only draft and redraw. |
| `q` | `n` | Close session, return cursor to `(parent, line)`. |
| `zz`/`zt`/`zb`/`z<CR>`/`z.`/`z-`/`<C-e>`/`<C-y>`/`<ScrollWheel*>` | `n` | Scroll `parent` via `screen.scroll_to`, then `place()`. Close to code if hidden. |
| `<C-d>`/`<C-u>`/`<C-f>`/`<C-b>` | `n` | Close session, run key in `parent`. |
| `i`/`a`/`I`/`A`/`o`/`O` | `n` (read-only sections only) | Optional convenience: focus nearest editable section (or reply) and enter insert mode. |
| Everything else (`i`, `dd`, `dw`, `p`, `u`, `<C-r>`, `v`, `<Esc>`, `vim.paste`, macros, plugins) | all | **Unmapped native Neovim.** `<Esc>` in insert mode returns to normal mode in the buffer. |

### 5. Public Jumps & Commands (`forge/init.lua`, `session.lua`)

- `Session.step_in()`: `CursorMoved` in code buffer steps into section 1 (moving down) or last section / reply (moving up).
- `Session.jump(forward, to_end)`:
  - Reads `open = state.open_thread` (works from any section, normal or insert).
  - Matches current thread in `marks.threads_in(bufnr)` by `thread.id` only (fixes uncommitted-line drift).
  - `to_end and forward` while not on the reply section focuses the current thread's reply section first.
- `forge.reply()` / `forge.comment()`: open session directly on the reply section and enter insert mode (`startinsert!`).
- `forget_unused()`: drops empty `state.new_threads` when neither `state.open_thread` nor `drafts:any(thread)` references them.

## Module Breakdown & Deletions

| File | Change |
|---|---|
| `ui/threads/session.lua` | **New** (~320 lines): replaces `view.lua` (566) + `reply.lua` (366). |
| `ui/threads/view.lua`, `reply.lua` | **Deleted** (removes `change_keys`, `ignore_motion`/`g@`, `vim.paste` patch, `undo_marked`, `restore_cursor`, `nearest_editable`, `mark_editable`). |
| `forge/drafts.lua` | Simplified (~100 lines): buffer-backed single source of truth. |
| `ui/threads/layout.lua` | Simplified (~280 lines): drops `starts` and `rail_ends`; adds `active_section` for `selected_icon`. |
| `ui/threads/marks.lua` | Updated (~370 lines): references `state.open_thread` only. |
| `ui/threads/screen.lua` | Unchanged (160 lines). |
| `forge/state.lua`, `forge/init.lua` | Replace `open_view` + `open_reply` with `open_thread`. |

## UX & Test Deltas

- **Intentional UX changes:**
  - `<Esc>` in insert mode returns to normal mode inside the comment/reply buffer (standard Vim) instead of closing a float.
  - `j`/`k` step between comment bodies rather than landing on headers, blank separator rows, or rails.
  - `<CR>` in insert mode: either newline (standard Vim, with normal-mode `<CR>` or `<C-s>` to send) or keep insert `<CR>` = send / `<C-j>` = newline.
- **Test updates:** tests coupling to `View` internals (header/blank-row cursor positions, `review_thread_editable` namespace, `<Esc>` closing `Reply` into `View`) update to section navigation; all forge, layout, scrolling, wrapping, undo, paste, draft, and spinner tests remain valid.
