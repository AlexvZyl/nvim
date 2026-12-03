-- Reply is the float written in over a thread's prompt to reply, or over our comment's text to edit it.
local Drafts = require("review.forge.drafts")
local layout = require("review.ui.threads.layout")
local marks = require("review.ui.threads.marks")
local screen = require("review.ui.threads.screen")
local state = require("review.forge.state")

---@class review.Reply
---@field parent integer The code's window it is over
---@field bufnr integer The code's buffer
---@field line integer The thread's line
---@field thread review.Thread
---@field comment integer? The edited comment's index, nil for a reply
---@field original string? The edited comment's body
---@field body string? The edit so far
---@field input integer The buffer written in
---@field winid integer
local Reply = {}
Reply.__index = Reply

-- Whether the text changes the original past spaces around it, which forges drop, so worth sending.
local function changes(text, original)
    return vim.trim(text or "") ~= vim.trim(original or "")
end

-- Drops new threads with nothing written or sending, once neither their reply nor their view is open. Later, so
-- going from one to the other keeps them.
function Reply.forget_unused()
    vim.schedule(state.guarded(function()
        local function is_open(ui, thread)
            return ui ~= nil and ui.thread.id == thread.id
        end
        local kept = vim.tbl_filter(function(thread)
            return is_open(state.open_reply, thread)
                or is_open(state.open_view, thread)
                or state.drafts:any(thread)
        end, state.new_threads)
        if #kept ~= #state.new_threads then
            state.new_threads = kept
            marks.mark_all()
        end
    end))
end

-- A new thread with the reply as its draft, in place of the thread being deleted, which the view on it goes to.
local function restart(thread, body)
    local new =
        vim.tbl_extend("force", thread, { id = "new:" .. thread.id, comments = {}, new = true })
    state.drafts:drop(thread)
    state.drafts:drop_buffers(thread, Drafts.key(thread))
    state.drafts:keep(new, nil, body)
    table.insert(state.new_threads, new)
    if state.open_view and state.open_view.thread.id == thread.id then
        state.open_view.thread = new
    end
    return new
end

-- Sends the body of the thread's comment of the index as its edit, deleting it when empty, or as the thread's reply.
-- Spins while sending, and drops the draft once sent.
function Reply.send(bufnr, line, thread, comment, body)
    local function redraw()
        if vim.api.nvim_buf_is_loaded(bufnr) then
            marks.mark_line(bufnr, line)
        end
    end
    local posting, key = state.generation, Drafts.key(thread, comment)
    -- Already sending, as Enter again would send it twice.
    if state.drafts:is_sending(key) then
        return redraw()
    end
    -- Nothing to send, so not kept as a draft either.
    if
        (body == "" and not comment)
        or (comment and not changes(body, thread.comments[comment].body))
    then
        state.drafts:drop(thread, comment)
        Reply.forget_unused()
        return redraw()
    end
    -- The thread is gone once its comments are deleted, so a reply starts it again.
    if not comment and state.drafts:deleting_all(thread) then
        thread = restart(thread, body)
        key = Drafts.key(thread)
        marks.mark(bufnr)
    end
    local deleting = comment and body == ""
    state.drafts:send_started(key)
    marks.spin()
    redraw()
    -- Drops the draft and what it was, as the threads loaded have it now.
    local function sent(result)
        state.drafts:send_done(key)
        state.drafts:drop(thread, comment)
        -- Loaded as the started thread instead, which the view on it goes to.
        if thread.new then
            state.new_threads = vim.tbl_filter(function(other)
                return other.id ~= thread.id
            end, state.new_threads)
            if state.open_view and state.open_view.thread.id == thread.id then
                state.open_view.thread = result
            end
        end
        if deleting then
            state.drafts:deleted(thread, comment)
        elseif not comment then
            -- Posted, so no longer undone into a draft.
            state.drafts:drop_buffers(thread, key)
        end
    end
    local function posted(result, reason)
        if posting ~= state.generation then
            return
        end
        if reason then
            state.drafts:send_done(key)
            redraw()
            return state.warn(reason)
        end
        -- Sending until loaded with it, so it spins until shown.
        require("review.forge").load(function()
            sent(result)
        end)
    end
    local integration = assert(state.integration)
    -- An emptied comment is deleted.
    if thread.new then
        integration:start(require("review.session").branch, thread, body, state.guarded(posted))
    elseif deleting then
        integration:delete(thread, comment, state.guarded(posted))
    elseif comment then
        integration:edit(thread, comment, body, state.guarded(posted))
    else
        integration:reply(thread, body, state.guarded(posted))
    end
end

-- Over its prompt after the rail, the prompt and their spaces, or the edit over its comment's text. Hidden while
-- its line is off screen.
function Reply:position()
    local text = marks.text_of(marks.rail_of(self.bufnr, self.line, self.thread), self.comment)
    local row = text and screen.row(self.parent, self.line, text.row)
    local top, bottom = screen.text_rows(self.parent)
    return {
        relative = "editor",
        row = row or 0,
        col = vim.fn.win_screenpos(self.parent)[2] - 1 + (text and text.col or 0),
        hide = row == nil or row < top or row > bottom,
    }
end

-- Moves it with its line.
function Reply:place()
    if vim.api.nvim_win_is_valid(self.winid) then
        vim.api.nvim_win_set_config(self.winid, self:position())
    end
end

function Reply:close()
    if self.winid and vim.api.nvim_win_is_valid(self.winid) then
        vim.api.nvim_win_close(self.winid, true)
    end
    if state.open_reply == self then
        state.open_reply = nil
    end
end

-- The rows it shows its text on, wrapped, nil before it opens.
function Reply:rows()
    return self.winid
        and vim.api.nvim_win_is_valid(self.winid)
        and vim.api.nvim_win_text_height(self.winid, {}).all
end

function Reply:text()
    return table.concat(vim.api.nvim_buf_get_lines(self.input, 0, -1, false), "\n")
end

-- Keeps the text as its draft, and closes.
function Reply:leave()
    if state.open_reply ~= self then
        return
    end
    -- Kept, as TextChangedI waits for typed keys to run out.
    state.drafts:keep(self.thread, self.comment, self:text())
    -- Its own undo step, as the float closes before insert mode ends.
    vim.api.nvim_buf_call(self.input, function()
        vim.cmd("let &undolevels = &undolevels")
    end)
    self:close()
    marks.mark_line(self.bufnr, self.line)
    Reply.forget_unused()
end

-- The cursor's row and display column in the text. Leaving insert mode then moves it a character left, where it
-- lands.
function Reply:cursor()
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    return {
        comment = self.comment,
        row = row,
        offset = vim.fn.strdisplaywidth(vim.api.nvim_get_current_line():sub(1, col)),
    }
end

-- The prompt grows with the draft, then the float. The thread says when it turns dirty or back.
local placeholder_namespace = vim.api.nvim_create_namespace("review_reply_placeholder")

-- Deleted over an emptied comment's edit, like the thread shows it.
function Reply:mark_placeholder()
    vim.api.nvim_buf_clear_namespace(self.input, placeholder_namespace, 0, -1)
    if self.comment and vim.trim(self:text()) == "" then
        vim.api.nvim_buf_set_extmark(self.input, placeholder_namespace, 0, 0, {
            virt_text = { { "Deleted", "ReviewThreadPlaceholder" } },
            virt_text_pos = "overlay",
        })
    end
end

function Reply:changed()
    local thread = self.thread
    local was = { marks.dirty(thread), marks.statuses_of(thread) }
    local text = self:text()
    self:mark_placeholder()
    if self.comment then
        self.body = text
    else
        state.drafts.replies[thread.id] = text
    end
    if state.open_reply ~= self then
        return
    end
    local rows = self:rows()
    local grew = vim.api.nvim_win_get_height(self.winid) ~= rows
    -- Or a status changed, the thread's or the comments'.
    if grew or not vim.deep_equal(was, { marks.dirty(thread), marks.statuses_of(thread) }) then
        marks.mark_line(self.bufnr, self.line)
    end
    if grew then
        vim.api.nvim_win_set_config(self.winid, { height = rows })
        -- From its first line, as it scrolled while shorter, like after o.
        vim.api.nvim_win_call(self.winid, function()
            vim.fn.winrestview({ topline = 1 })
        end)
    end
end

-- Esc and q keep the draft, Enter sends it, then each calls back with where the cursor was and the thread's line
-- now.
function Reply:map(on_close)
    local function leave_with(cursor)
        self:leave()
        if on_close then
            on_close(cursor, self.line)
        end
    end
    local function map(modes, key, fn)
        vim.keymap.set(modes, key, state.guarded(fn), { buffer = self.input })
    end
    -- Esc leaves from insert mode too, like a chat's box.
    map({ "i", "n" }, "<Esc>", function()
        local cursor = self:cursor()
        vim.cmd.stopinsert()
        leave_with(cursor)
    end)
    map("n", "q", function()
        leave_with(self:cursor())
    end)
    -- Past the text, like after a change in the thread, leaves it and moves on in the thread.
    for _, key in ipairs({ "j", "<Down>", "k", "<Up>" }) do
        local down = key == "j" or key == "<Down>"
        map("n", key, function()
            local count = vim.v.count1
            local line = vim.fn.line(".") + (down and count or -count)
            if line >= 1 and line <= vim.fn.line("$") then
                return vim.cmd("normal! " .. count .. (down and "j" or "k"))
            end
            leave_with(self:cursor())
            vim.api.nvim_feedkeys(count .. vim.keycode(key), "m", false)
        end)
    end
    -- Enter posts, Ctrl-j is a new line.
    map({ "i", "n" }, "<CR>", function()
        local body = vim.trim(self:text())
        -- Back on the comment after an edit, else on the prompt.
        local cursor = self.comment and self:cursor() or nil
        vim.cmd.stopinsert()
        leave_with(cursor)
        Reply.send(self.bufnr, self.line, self.thread, self.comment, body)
    end)
end

-- Opens a float to reply over the thread's prompt, or to edit the comment of the index over its text. With a start,
-- the cursor starts there by its key, like A.
function Reply.open(winid, bufnr, line, thread, on_close, comment, start)
    if state.open_reply then
        state.open_reply:leave()
    end
    -- As last loaded, like after an edit was saved.
    thread = (marks.rail_of(bufnr, line, thread) or {}).thread or thread
    local original = comment and thread.comments[comment].body
    local self = setmetatable({
        parent = winid,
        bufnr = bufnr,
        line = line,
        thread = thread,
        comment = comment,
        original = original,
        body = comment and (state.drafts:get(thread, comment) or original),
    }, Reply)
    state.open_reply = self
    marks.mark_line(bufnr, line)
    local text = marks.text_of(marks.rail_of(bufnr, line, thread), comment)
    self.input = state.drafts:buffer(thread, comment, self.body or state.drafts:get(thread) or "")
    -- Set again for this float.
    vim.api.nvim_clear_autocmds({ buffer = self.input })
    self.winid = vim.api.nvim_open_win(
        self.input,
        true,
        vim.tbl_extend("force", self:position(), {
            width = math.max(text.width, 1),
            height = math.max(vim.api.nvim_buf_line_count(self.input), 1),
            style = "minimal",
            -- Over the rail, rather than in 'winborder'.
            border = "none",
            zindex = 40,
        })
    )
    vim.wo[self.winid].winhighlight = "Normal:ReviewThreadText"
    -- At words like the thread, its rows then made as many as the float's.
    vim.wo[self.winid].linebreak = true
    vim.wo[self.winid].showbreak = "NONE"
    vim.wo[self.winid].breakindent = false
    vim.api.nvim_win_set_height(self.winid, self:rows())
    marks.mark_line(bufnr, line)
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = self.input,
        callback = state.guarded(function()
            self:changed()
        end),
    })
    vim.api.nvim_create_autocmd("WinLeave", {
        buffer = self.input,
        once = true,
        callback = vim.schedule_wrap(state.guarded(function()
            self:leave()
        end)),
    })
    self:map(on_close)
    self:mark_placeholder()
    if start then
        -- From the row it shows on to its line.
        local at = text.starts[math.min(start.row, #text.starts)]
        local row = math.min(at.line, vim.api.nvim_buf_line_count(self.input))
        local rest = vim.api.nvim_buf_get_lines(self.input, row - 1, row, false)[1]:sub(at.col + 1)
        local offset = math.min(start.offset, vim.fn.strdisplaywidth(rest))
        local col = at.col + (offset > 0 and #layout.fit(rest, offset) or 0)
        vim.api.nvim_win_set_cursor(self.winid, { row, col })
        -- Before keys typed after it, like the motion of dw.
        vim.api.nvim_feedkeys(start.key, "ni", false)
    else
        vim.cmd.startinsert({ bang = true })
    end
end

return Reply
