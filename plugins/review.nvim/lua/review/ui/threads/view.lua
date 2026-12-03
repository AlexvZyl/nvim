-- View is the thread the cursor stepped into: a float over its virtual lines that the cursor moves through.
local config = require("review.config")
local layout = require("review.ui.threads.layout")
local marks = require("review.ui.threads.marks")
local Reply = require("review.ui.threads.reply")
local screen = require("review.ui.threads.screen")
local state = require("review.forge.state")

---@class review.View
---@field parent integer The code's window it is over
---@field bufnr integer The code's buffer
---@field line integer The thread's line
---@field thread review.Thread
---@field buf integer Its own buffer, the thread's rows
---@field winid integer
---@field rail_ends table<integer, integer> Where each row's rail ends, by row
local View = {}
View.__index = View

local rows_namespace = vim.api.nvim_create_namespace("review_thread_view")
local editable_namespace = vim.api.nvim_create_namespace("review_thread_editable")

-- Puts the cursor on the line of the window, without stepping into a thread for it.
local function go_to_line(winid, line)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    line = math.max(math.min(line, vim.api.nvim_buf_line_count(bufnr)), 1)
    state.cursors[winid] = state.cursor_at(bufnr, line)
    vim.api.nvim_set_current_win(winid)
    vim.api.nvim_win_set_cursor(winid, { line, vim.api.nvim_win_get_cursor(winid)[2] })
end

function View:rail()
    return marks.rail_of(self.bufnr, self.line, self.thread)
end

-- Draws the thread's rows into it, like its virtual lines. Nil when the thread is gone, else its rows and rail.
function View:fill()
    local rail, mark_id = self:rail()
    if not rail then
        return nil
    end
    -- As last loaded, like after an edit was saved.
    self.thread = rail.thread
    local virt_lines = vim.api.nvim_buf_get_extmark_by_id(
        self.bufnr,
        marks.namespace,
        mark_id,
        { details = true }
    )[3].virt_lines
    local rows = vim.list_slice(virt_lines, rail.first_row, rail.first_row + rail.rows - 1)
    self.rail_ends = layout.write(self.buf, rows_namespace, rows)
    return #rows, rail
end

-- Over the thread, from the window's first column, only its rows in the window. Hidden while its line is off
-- screen. Also returns how many rows are scrolled off above it.
function View:position(rows, rail)
    local first = screen.row(self.parent, self.line, rail.first_row)
    local top, bottom = screen.text_rows(self.parent)
    local skipped = first and math.max(top - first, 0) or 0
    local shown = first and math.min(rows, bottom - first + 1) - skipped or 0
    return {
        relative = "editor",
        row = shown > 0 and first + skipped or 0,
        col = vim.fn.win_screenpos(self.parent)[2] - 1,
        width = vim.api.nvim_win_get_width(self.parent),
        height = math.max(shown, 1),
        hide = shown < 1,
    },
        skipped
end

-- Shows its rows from the first in the window, the cursor kept on them.
function View:scroll(position, skipped)
    if position.hide then
        return
    end
    local row, col = unpack(vim.api.nvim_win_get_cursor(self.winid))
    local shown_row = math.min(math.max(row, skipped + 1), skipped + position.height)
    if shown_row ~= row then
        vim.api.nvim_win_set_cursor(self.winid, { shown_row, col })
    end
    vim.api.nvim_win_call(self.winid, function()
        vim.fn.winrestview({ topline = skipped + 1 })
    end)
end

-- Fills and places it again, closing it once its thread or window is gone.
function View:refresh()
    if not vim.api.nvim_win_is_valid(self.parent) then
        return self:close()
    end
    local rows, rail = self:fill()
    if not rows then
        return self:close()
    end
    local position, skipped = self:position(rows, rail)
    vim.api.nvim_win_set_config(self.winid, position)
    self:scroll(position, skipped)
    self:mark_editable()
end

function View:close()
    if state.open_view == self then
        state.open_view = nil
    end
    if self.winid and vim.api.nvim_win_is_valid(self.winid) then
        vim.api.nvim_win_close(self.winid, true)
    end
    Reply.forget_unused()
end

-- Scrolling the code

-- The screen row of its cursor, past the window when scrolled off it.
function View:cursor_screen_row()
    local rail = self:rail()
    local view_row = vim.api.nvim_win_get_cursor(self.winid)[1]
    return rail and screen.row(self.parent, self.line, rail.first_row + view_row - 1)
end

-- Scrolls the code to put its row, from 1, at the window's row, from 0.
function View:scroll_row_to(view_row, window_row)
    screen.scroll_to(self.parent, self.line, self:rail().first_row + view_row - 1, window_row)
end

-- Scrolls the code to show its cursor, like the cursor moving past the window's edge.
function View:keep_cursor_shown()
    local row = self:cursor_screen_row()
    if row then
        local top, bottom = screen.text_rows(self.parent)
        local view_row = vim.api.nvim_win_get_cursor(self.winid)[1]
        if row < top then
            self:scroll_row_to(view_row, 0)
        elseif row > bottom then
            self:scroll_row_to(view_row, bottom - top)
        end
    end
end

-- Editing

-- The editable text nearest its cursor, our comment or the prompt, and where the cursor goes in it by the key.
function View:nearest_editable(key)
    local rail = self:rail()
    local view_row, view_col = unpack(vim.api.nvim_win_get_cursor(self.winid))
    local mark_row = rail.first_row + view_row - 1
    local column = vim.fn.virtcol({ view_row, view_col + 1 }, false, self.winid) - 1
    local opens_line = key == "o" or key == "O"
    local nearest
    -- From a comment's header.
    local function consider(comment, text, last_row)
        local first_row = text.header_row or text.row
        local distance = math.max(first_row - mark_row, mark_row - last_row, 0)
        if nearest and distance >= nearest.distance then
            return
        end
        local start
        if distance == 0 then
            local on_text = mark_row >= text.row
            start = {
                row = math.max(mark_row - text.row + 1, 1),
                offset = on_text and math.max(column - text.col, 0) or 0,
                key = key,
                on_text = on_text,
            }
        elseif mark_row > last_row then
            start = {
                row = last_row - text.row + 1,
                offset = math.huge,
                key = opens_line and key or "A",
            }
        else
            start = { row = 1, offset = 0, key = opens_line and key or "i" }
        end
        nearest = {
            comment = comment,
            distance = distance,
            -- The prompt's placeholder is no text to start in.
            start = (comment or state.drafts:get(self.thread)) and start,
            last_row = last_row,
            mark_row = text.row,
        }
    end
    local author = state.integration and state.integration.author
    for i, text in ipairs(rail.texts) do
        if self.thread.comments[i].author == author then
            consider(i, text, text.row + text.rows - 1)
        end
    end
    -- Above the empty last row.
    consider(nil, rail.prompt, rail.first_row + rail.rows - 2)
    return nearest
end

-- Marks the first row of the text i goes to with the selected icon, in the cell against the rail.
function View:mark_editable()
    vim.api.nvim_buf_clear_namespace(self.buf, editable_namespace, 0, -1)
    local row = self:nearest_editable("i").mark_row - self:rail().first_row
    local group = self.thread.resolved and "ReviewThreadResolved" or "ReviewThread"
    local rail_end = self.rail_ends[row + 1]
    if rail_end then
        vim.api.nvim_buf_set_extmark(self.buf, editable_namespace, row, rail_end, {
            virt_text = {
                {
                    require("review.ui.threads.layout").cell(config.options.forge.selected_icon),
                    { group, "ReviewThreadEditable" },
                },
            },
            virt_text_pos = "overlay",
        })
    end
end

-- Undoes, or redoes, the changes of what i goes to by the count, keeping the text as its draft.
function View:undo_marked(redo)
    local nearest, thread = self:nearest_editable("i"), self.thread
    local buf = state.drafts:existing_buffer(thread, nearest.comment)
    local tree = buf and vim.fn.undotree(buf)
    if not tree or (redo and tree.seq_cur >= tree.seq_last) or (not redo and tree.seq_cur == 0) then
        return state.warn(redo and "Nothing to redo" or "Nothing to undo")
    end
    local count = vim.v.count1
    -- Not :undo N, which goes to change N.
    vim.api.nvim_buf_call(buf, function()
        for _ = 1, count do
            vim.cmd(redo and "silent redo" or "silent undo")
        end
    end)
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    state.drafts:keep(thread, nearest.comment, text)
    marks.mark_line(self.bufnr, self.line)
end

-- Writes in the editable text nearest the cursor by the key, editing our comment or replying, then comes back.
-- With only_edit, only on our comment's text or a written reply.
-- Does nothing with the motion of an operator, then puts the operator function back.
local saved_operatorfunc
function View.ignore_motion()
    vim.go.operatorfunc = saved_operatorfunc
end

function View:write(key, only_edit)
    local nearest = self:nearest_editable(key)
    -- p on the prompt's placeholder, as there is no text to start in.
    local on_placeholder = not (nearest.comment or nearest.start) and nearest.distance == 0
    if on_placeholder and key:match("^%d*[pP]$") then
        return self:reply(nil, { row = 1, offset = 0, key = key })
    end
    -- Quietly, as a warning would get in the way, taking what the key waits for so it does not run on its own.
    if only_edit and not (nearest.start and nearest.start.on_text) then
        local last = key:sub(-1)
        if last == "r" then
            vim.fn.getcharstr()
        elseif last:match("[dc<>]") then
            saved_operatorfunc = vim.go.operatorfunc
            vim.go.operatorfunc = "v:lua.require'review.ui.threads.view'.ignore_motion"
            vim.api.nvim_feedkeys("g@", "ni", false)
        end
        return
    end
    self:reply(nearest.comment, nearest.start)
end

-- A paste from the terminal goes where i does, as the thread's rows cannot change.
local paste = vim.paste
function vim.paste(lines, phase)
    local view = state.open_view
    if view and phase < 2 and vim.api.nvim_get_current_buf() == view.buf then
        view:write("a")
    end
    return paste(lines, phase)
end

-- Replies to the thread, or edits the comment of the index, then comes back. With a start, from there by its key.
function View:reply(comment, start)
    self:close()
    vim.api.nvim_set_current_win(self.parent)
    Reply.open(self.parent, self.bufnr, self.line, self.thread, function(cursor, line)
        View.open(self.parent, self.bufnr, line, self.thread, true, cursor)
    end, comment, start)
end

-- Leaves down or up, for the thread next to it under the same line, or the lines around it.
function View:step_out(down)
    local threads = marks.threads_on(self.bufnr, self.line)
    for i, thread in ipairs(threads) do
        local next_thread = threads[i + (down and 1 or -1)]
        if thread.id == self.thread.id and next_thread then
            return View.open(self.parent, self.bufnr, self.line, next_thread, not down)
        end
    end
    self:close()
    go_to_line(self.parent, down and self.line + 1 or self.line)
end

-- Keys

-- Changes in normal mode, like dw or dd, edit ours, the rest of the keys typed in the edit.
local change_keys =
    { "d", "c", "x", "X", "s", "S", "r", "R", "D", "C", "p", "P", "J", "~", "<", ">" }
local scroll_steps = { ["<C-e>"] = -1, ["<C-y>"] = 1 }

-- Scrolls the code by the key, which it follows, from any row of the thread. With a count, for a line of the code.
-- Scrolled off screen, the cursor goes to the code.
function View:scroll_key(key, count)
    count = count or (vim.v.count > 0 and vim.v.count or "")
    local row, view_row = self:cursor_screen_row(), vim.api.nvim_win_get_cursor(self.winid)[1]
    local top, bottom = screen.text_rows(self.parent)
    if screen.places[key] and count == "" and row then
        self:scroll_row_to(view_row, screen.place_row(self.parent, screen.places[key]))
    elseif scroll_steps[key] and row then
        -- The cursor then kept in the window, like in code.
        self:scroll_row_to(view_row, row - top + scroll_steps[key] * (count == "" and 1 or count))
    else
        vim.api.nvim_win_call(self.parent, function()
            vim.cmd("normal! " .. count .. vim.keycode(key))
        end)
    end
    self:refresh()
    if state.open_view == self and vim.api.nvim_win_get_config(self.winid).hide then
        self:close()
        go_to_line(self.parent, vim.api.nvim_win_get_cursor(self.parent)[1])
    end
end

-- Moves the cursor down or up through its rows, stepping out past them, the empty first and last rows too.
function View:move(down)
    local past = down and vim.fn.line(".") + vim.v.count1 > vim.fn.line("$") - 1
        or not down and vim.fn.line(".") - vim.v.count1 < 2
    if past then
        return self:step_out(down)
    end
    vim.cmd("normal! " .. vim.v.count1 .. (down and "j" or "k"))
    self:keep_cursor_shown()
    self:refresh()
end

function View:map()
    local function map(keys, fn)
        for _, key in ipairs(keys) do
            vim.keymap.set(
                "n",
                key,
                state.guarded(function()
                    fn(key)
                end),
                { buffer = self.buf, nowait = true }
            )
        end
    end
    map({ "j", "<Down>", "k", "<Up>" }, function(key)
        self:move(key == "j" or key == "<Down>")
    end)
    -- Esc stays, like after leaving a reply with it.
    map({ "q" }, function()
        self:close()
        go_to_line(self.parent, self.line)
    end)
    map({ "i", "a", "I", "A", "o", "O" }, function(key)
        self:write(key)
    end)
    -- Sends what is marked, like Enter in the edit, when it has a draft.
    map({ "<CR>" }, function()
        local nearest = self:nearest_editable("i")
        local draft = state.drafts:get(self.thread, nearest.comment)
        if draft then
            Reply.send(self.bufnr, self.line, self.thread, nearest.comment, vim.trim(draft))
        end
    end)
    map({ "u", "<C-r>" }, function(key)
        self:undo_marked(key == "<C-r>")
    end)
    map(change_keys, function(key)
        self:write((vim.v.count > 0 and vim.v.count or "") .. key, true)
    end)
    map({ "zz", "zt", "zb", "z<CR>", "z.", "z-", "<C-e>", "<C-y>" }, function(key)
        self:scroll_key(key)
    end)
    -- Over the thread too, as its rows would scroll instead.
    map({ "<ScrollWheelDown>", "<ScrollWheelUp>" }, function(key)
        local step = tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3
        self:scroll_key(key == "<ScrollWheelDown>" and "<C-e>" or "<C-y>", step)
    end)
    -- These move the cursor through the code, so they run there.
    map({ "<C-d>", "<C-u>", "<C-f>", "<C-b>" }, function(key)
        local count = vim.v.count > 0 and vim.v.count or ""
        self:close()
        go_to_line(self.parent, self.line)
        vim.cmd("normal! " .. count .. vim.keycode(key))
    end)
end

-- Opening

-- Puts the cursor where it was in a draft or comment, as far as the thread shows the same.
function View:restore_cursor(rail, rows, draft_cursor)
    local text = marks.text_of(rail, draft_cursor.comment)
    if not text then
        return
    end
    -- From its line to the row it shows on.
    local text_row, offset = 1, draft_cursor.offset
    for i, at in ipairs(text.starts) do
        local on_line = at.line == draft_cursor.row
        if at.line < draft_cursor.row or on_line and at.vcol <= draft_cursor.offset then
            text_row, offset = i, draft_cursor.offset - (on_line and at.vcol or 0)
        end
    end
    local winid = self.winid
    local row = math.min(text.row - rail.first_row + text_row, rows)
    local col = vim.fn.virtcol2col(winid, row, text.col + offset + 1)
    vim.api.nvim_win_set_cursor(winid, { row, math.max(col - 1, 0) })
    -- Leaving insert mode then moves it a character left, but like in code not past the start of the text.
    vim.schedule(function()
        if state.open_view ~= self or not vim.api.nvim_win_is_valid(winid) then
            return
        end
        local cursor = vim.api.nvim_win_get_cursor(winid)
        if vim.fn.virtcol({ cursor[1], cursor[2] + 1 }, false, winid) - 1 < text.col then
            local text_start = vim.fn.virtcol2col(winid, cursor[1], text.col + 1)
            vim.api.nvim_win_set_cursor(winid, { cursor[1], math.max(text_start - 1, 0) })
        end
    end)
end

-- Opens it on the thread under the line of the window, the cursor on its first row or its prompt, or where the
-- cursor was in a draft or comment.
function View.open(parent, bufnr, line, thread, at_prompt, draft_cursor)
    if state.open_view then
        state.open_view:close()
    end
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    -- Written only by fill, as changes edit through a reply.
    vim.bo[buf].modifiable = false
    local self = setmetatable(
        { parent = parent, bufnr = bufnr, line = line, thread = thread, buf = buf },
        View
    )
    state.open_view = self
    local rows, rail = self:fill()
    if not rail then
        state.open_view = nil
        return vim.api.nvim_buf_delete(buf, { force = true })
    end
    local position = self:position(rows, rail)
    self.winid = vim.api.nvim_open_win(
        buf,
        true,
        vim.tbl_extend("force", position, { style = "minimal", border = "none", zindex = 30 })
    )
    -- Scrolled by the code's window.
    vim.wo[self.winid].scrolloff = 0
    vim.wo[self.winid].winhighlight = "NormalFloat:Normal"
    vim.wo[self.winid].wrap = false
    -- The code's cursor on the thread's line, for its cursorline, unless scrolled off, as the code would scroll back
    -- to it.
    state.cursors[parent] = state.cursor_at(bufnr, line)
    if vim.fn.screenpos(parent, line, 1).row ~= 0 then
        vim.api.nvim_win_set_cursor(parent, { line, vim.api.nvim_win_get_cursor(parent)[2] })
    end
    -- On the text, after the gutter, the rail and its space.
    -- Within the empty first and last rows.
    local first_text, start_row = rail.texts[1] or rail.prompt, at_prompt and rows - 1 or 2
    local start_col = vim.fn.virtcol2col(self.winid, start_row, first_text.col + 1) - 1
    vim.api.nvim_win_set_cursor(self.winid, { start_row, math.max(start_col, 0) })
    if draft_cursor then
        self:restore_cursor(rail, rows, draft_cursor)
    end
    self:keep_cursor_shown()
    self:refresh()
    if state.open_view ~= self then
        return
    end
    self:map()
    self:mark_editable()
    vim.api.nvim_create_autocmd("CursorMoved", {
        buffer = buf,
        callback = state.guarded(function()
            self:mark_editable()
        end),
    })
    -- Leaving it another way, like with the mouse, closes it.
    vim.api.nvim_create_autocmd("WinLeave", {
        buffer = buf,
        once = true,
        callback = vim.schedule_wrap(function()
            if state.open_view == self and vim.api.nvim_get_current_win() ~= self.winid then
                self:close()
            end
        end),
    })
end

-- Steps into the thread the cursor moved past by a line, from its line or the line below it.
function View.step_in()
    local winid, bufnr, line =
        vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local before = state.cursors[winid]
    state.cursors[winid] = state.cursor_at(bufnr, line)
    if
        not before
        or before.bufnr ~= bufnr
        or before.tick ~= vim.b[bufnr].changedtick
        or vim.api.nvim_get_mode().mode ~= "n"
    then
        return
    end
    -- Down into the first thread under the line before, or up into the last under this one, at its prompt.
    local down = line == before.line + 1
    if down or line == before.line - 1 then
        local threads = marks.threads_on(bufnr, down and before.line or line)
        local thread = down and threads[1] or threads[#threads]
        if thread then
            View.open(winid, bufnr, down and before.line or line, thread, not down)
        end
    end
end

-- Steps into the next or previous thread, on its first row, from the thread it is in or the cursor's line, like
-- the hunk jumps. Threads under a line are after it. With to_end on its prompt, forward first the open thread's.
function View.jump(forward, to_end)
    local open = state.open_view
    local before_end = open and vim.fn.line(".", open.winid) < vim.fn.line("$", open.winid) - 1
    if to_end and forward and before_end then
        return View.open(open.parent, open.bufnr, open.line, open.thread, true)
    end
    local winid = open and open.parent or vim.api.nvim_get_current_win()
    local bufnr, cursor_line = vim.api.nvim_win_get_buf(winid), vim.fn.line(".", winid)
    local threads, target = marks.threads_in(bufnr), nil
    for i, found in ipairs(threads) do
        if open and found.line == open.line and found.thread.id == open.thread.id then
            target = threads[i + (forward and 1 or -1)]
            break
        elseif not open and forward and found.line >= cursor_line then
            target = found
            break
        elseif not open and not forward and found.line < cursor_line then
            target = found
        end
    end
    if target then
        if open then
            open:close()
        end
        View.step_to(winid, target.thread, target.line, to_end)
    end
end

-- Steps into the thread in the window, on its first row or prompt, else goes to the line, like when threads are
-- hidden.
function View.step_to(winid, thread, line, at_prompt)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    for _, found in ipairs(marks.threads_in(bufnr)) do
        if found.thread.id == thread.id then
            line, thread = found.line, found.thread
            -- The code scrolled to the thread's line first, for the thread to show.
            go_to_line(winid, line)
            return View.open(winid, bufnr, line, thread, at_prompt)
        end
    end
    go_to_line(winid, line)
end

return View
