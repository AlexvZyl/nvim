-- Threads of the branch's pull request, on the lines they are at now. Errors stop only this, not the review.
local anchor = require("review.forge.anchor")
local config = require("review.config")
local Diff = require("review.data.diff")
local git = require("review.git")
local session = require("review.session")
local Text = require("review.data.text")

local M = {}

local namespace = vim.api.nvim_create_namespace("review_threads")
local augroup = vim.api.nvim_create_augroup("review_forge", { clear = true })

local integration
-- Of the pull request, as last loaded.
M.threads = {}
-- Why there are no threads, like no pull request.
M.missing_reason = nil
-- Unresolved threads by repo path, outdated ones too, for the panel.
M.open_counts = {}
-- Toggled off hides the marks. Kept across reviews.
M.shown = true
-- Drafts of replies by thread id, kept when the reply closes unsent.
M.drafts = {}
-- Drafts of edits by comment index, by thread id, kept when the edit closes unsaved.
M.edit_drafts = {}
-- Replies, edits and deletes sent and not done, by the key of their text.
local sending = {}
-- The buffers comments and replies are written in, kept hidden for their undo, by "thread id:comment index" or
-- "thread id:reply".
local text_buffers = {}
-- Spins the status of threads sending, with its frame of the sending icons.
local spinner = { frame = 1 }
-- The threads under each line, in one mark so they show in order, by mark id, by buffer. Each is its thread, its
-- first row and rows in the mark, and its reply prompt's and comments' texts: their rows in the mark, column and
-- width.
local rails_by_mark = {}
-- The open reply or edit: its window, the thread, its line and buffer, and the window it is over. An edit has the
-- comment's index and the text so far.
local replying
-- Moves the reply with its line, defined with the reply.
local place_reply
-- The thread the cursor stepped into: its float and buffer, the thread, its line and buffer, and the window it is
-- over.
local viewing
-- Fills and places the view again, defined with it.
local refresh_view
-- Spins the status of threads sending, defined with the spinner.
local spin
-- Marks what i goes to in the view, defined with it.
local mark_editable
-- Scrolling the code with the view, defined with it.
local cursor_screen_row, scroll_row_to, keep_cursor_shown
-- Where the cursor was by window, to step into the threads it moves past a line at a time.
local cursors = {}
-- The window width each buffer's boxes fit, by buffer.
local drawn_widths = {}
-- Each file at a commit, by "commit:path", false when git has none. Threads of a file share commits.
local texts_at = {}
-- Callbacks of a stopped forge are dropped.
local generation = 0
-- The generation of the load not back yet, as loads wait for it, and whether one was asked for meanwhile.
local loading_generation
local load_again = false
-- Loads the threads again every refresh interval.
local refresh_timer

-- Whether the text changes the original past spaces around it, which forges drop, so worth sending.
local function changes(text, original)
    return vim.trim(text or "") ~= vim.trim(original or "")
end

-- Whether a reply, edit or delete of the thread is sending.
local function sending_in(thread)
    for key, count in pairs(sending) do
        if count > 0 and vim.startswith(key, thread.id .. ":") then
            return true
        end
    end
    return false
end

-- Whether the thread has a draft, an open edit that changed it, or something sending.
local function dirty(thread)
    local changing = replying ~= nil
        and replying.thread.id == thread.id
        and replying.comment ~= nil
        and replying.body ~= replying.original
    return changing
        or (M.drafts[thread.id] or "") ~= ""
        or next(M.edit_drafts[thread.id] or {}) ~= nil
        or sending_in(thread)
end

-- The status at the top right of the thread's comment of the index, or its reply: spinning while sending, dirty
-- while changed and not sent, else none.
local function status_of(thread, comment)
    local options = config.options.forge
    if (sending[thread.id .. ":" .. (comment or "reply")] or 0) > 0 then
        return { options.sending_icons[spinner.frame], "ReviewThreadSending" }
    end
    local changed
    if comment then
        local editing = replying ~= nil
            and replying.thread.id == thread.id
            and replying.comment == comment
        changed = (M.edit_drafts[thread.id] or {})[comment] ~= nil
            or (editing and replying.body ~= replying.original)
    else
        changed = (M.drafts[thread.id] or "") ~= ""
    end
    return changed and { options.dirty_icon, "ReviewThreadDirty" } or nil
end

-- The statuses of the thread's comments by index, and of its reply.
local function statuses_of(thread)
    local statuses = { reply = status_of(thread) }
    for i in ipairs(thread.comments) do
        statuses[i] = status_of(thread, i)
    end
    return statuses
end

local function text_at(commit, repo_path)
    local key = commit .. ":" .. repo_path
    if texts_at[key] == nil then
        local data = git.run("show", key)
        texts_at[key] = data and Text.new(data) or false
    end
    return texts_at[key] or nil
end

local function repo_path_of(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    if vim.bo[bufnr].buftype ~= "" or name == "" then
        return nil
    end
    return session.cwd_prefix .. vim.fn.fnamemodify(name, ":.")
end

-- The loaded buffer of the file, by its repo path.
local function loaded_buffer(repo_path)
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) and repo_path_of(bufnr) == repo_path then
            return bufnr
        end
    end
end

local function cwd_path_of(repo_path)
    return vim.startswith(repo_path, session.cwd_prefix) and repo_path:sub(#session.cwd_prefix + 1)
        or repo_path
end

local function first_line(text)
    return text:match("^[^\n]*")
end

-- The line the thread is at in the text, and whether it is outdated: its line changed since the thread's commit,
-- so it is at what replaced it. Nil when git has no file at the commit.
local function line_in(thread, text, diffs)
    if diffs[thread.commit] == nil then
        local at_commit = text_at(thread.commit, thread.path)
        diffs[thread.commit] = at_commit and Diff.new(at_commit, text) or false
    end
    if diffs[thread.commit] then
        return anchor.locate(diffs[thread.commit], thread.line)
    end
end

local function buffer_text(bufnr)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    return Text.new(table.concat(lines, "\n") .. (vim.bo[bufnr].eol and "\n" or ""))
end

-- The cells before the rail, all of the statuscolumn but its last three: on a changed line a space like the line's,
-- then its sign in the diff background of its number, else blank in Normal's.
local function gutter_chunks(winid, bufnr, line_group)
    -- Measured like for deleted lines, as textoff can be off until the window draws, like after focus comes back.
    local buffer = require("review.ui.buffer").get(bufnr)
    local width =
        math.max((buffer and buffer.gutter_width or vim.fn.getwininfo(winid)[1].textoff) - 3, 0)
    local sign = line_group
        and config.options.signs[line_group == "ReviewLocalAdd" and "uncommitted" or "committed"]
    if not sign or width < 1 + vim.fn.strdisplaywidth(sign) then
        return width > 0
                and { { string.rep(" ", width), line_group and line_group .. "Nr" or "Normal" } }
            or {}
    end
    local number_group = line_group .. "Nr"
    local sign_group = line_group == "ReviewLocalAdd" and "ReviewSignLocalAdd" or "ReviewSignAdd"
    local chunks = { { " ", "LineNr" }, { sign, { number_group, sign_group } } }
    local rest = width - 1 - vim.fn.strdisplaywidth(sign)
    if rest > 0 then
        table.insert(chunks, { string.rep(" ", rest), number_group })
    end
    return chunks
end

-- Jumps to the next or previous thread's line, like to hunks.
function M.jump(forward)
    local bufnr, cursor_line = vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local target
    for _, found in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, namespace, 0, -1, {})) do
        local line = found[2] + 1
        if forward and line > cursor_line then
            target = target or line
        elseif not forward and line < cursor_line then
            target = line
        end
    end
    if target then
        vim.api.nvim_win_set_cursor(0, { target, 0 })
    end
end

-- Marks each thread of the buffer's file at its line. Marks then move with edits.
local function mark(bufnr)
    vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    rails_by_mark[bufnr] = {}
    if not M.shown then
        return
    end
    local repo_path = repo_path_of(bufnr)
    local text, diffs = nil, {}
    local winid = vim.fn.win_findbuf(bufnr)[1] or vim.api.nvim_get_current_win()
    local window_width = vim.api.nvim_win_get_width(winid)
    drawn_widths[bufnr] = window_width
    -- The threads by line, with whether each is outdated.
    local threads_by_line, lines = {}, {}
    for _, thread in ipairs(M.threads) do
        if thread.path == repo_path then
            text = text or buffer_text(bufnr)
            local line, outdated = line_in(thread, text, diffs)
            if line then
                line = math.min(line, vim.api.nvim_buf_line_count(bufnr))
                if not threads_by_line[line] then
                    threads_by_line[line] = {}
                    table.insert(lines, line)
                end
                table.insert(threads_by_line[line], { thread = thread, outdated = outdated })
            end
        end
    end
    for _, line in ipairs(lines) do
        local virt_lines, rails = {}, {}
        for _, found in ipairs(threads_by_line[line]) do
            local thread, outdated = found.thread, found.outdated
            -- The rest of the row keeps the line's background, added or not.
            local line_group = require("review.ui.render").changed_lines(bufnr)[line]
            local options = config.options.forge
            local ours = replying ~= nil
                and replying.bufnr == bufnr
                and replying.thread.id == thread.id
            local rail_lines, prompt, texts = require("review.ui.thread").rail(thread, {
                gutter = gutter_chunks(winid, bufnr, line_group),
                line_group = line_group,
                window_width = window_width,
                min_width = options.min_width,
                max_width = options.max_width,
                outdated = outdated,
                icon = options.thread_icon,
                outdated_icon = options.outdated_icon,
                rail = options.rail,
                reply_prompt = options.reply_prompt,
                draft = M.drafts[thread.id],
                edit_drafts = M.edit_drafts[thread.id],
                editable_mark = options.editable_mark,
                statuses = statuses_of(thread),
                synced = not dirty(thread),
                synced_icon = options.synced_icon,
                unsynced_icon = options.unsynced_icon,
                replying = ours and not replying.comment,
                editing = ours and replying.comment and {
                    index = replying.comment,
                    body = replying.body,
                } or nil,
            })
            local first_row = #virt_lines + 1
            vim.list_extend(virt_lines, rail_lines)
            for _, text in ipairs(vim.list_extend({ prompt }, texts)) do
                text.row = first_row + text.row - 1
                text.header_row = text.header_row and first_row + text.header_row - 1
            end
            table.insert(rails, {
                thread = thread,
                first_row = first_row,
                rows = #rail_lines,
                prompt = prompt,
                texts = texts,
            })
        end
        local id = vim.api.nvim_buf_set_extmark(
            bufnr,
            namespace,
            line - 1,
            0,
            { virt_lines = virt_lines, virt_lines_leftcol = true }
        )
        rails_by_mark[bufnr][id] = rails
    end
    if viewing and viewing.bufnr == bufnr then
        refresh_view()
    end
end

local function mark_all()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) then
            mark(bufnr)
        end
    end
end

local function warn(message)
    vim.notify(message, vim.log.levels.WARN)
end

-- Stops on the first error, keeping the review running.
local function guarded(fn)
    return function(...)
        local ok, message = pcall(fn, ...)
        if not ok then
            M.stop()
            vim.schedule(function()
                vim.notify(
                    "review.nvim threads stopped after an error, run :Review to resume:\n"
                        .. message,
                    vim.log.levels.ERROR
                )
            end)
        end
    end
end

-- Loads the threads again, marking them.
M.load = guarded(function()
    -- Stopped after an error.
    if not integration then
        return
    end
    -- A forge's process can take longer than the refresh interval. Then once more for what changed meanwhile.
    if loading_generation == generation then
        load_again = true
        return
    end
    local loading = generation
    loading_generation = loading
    integration:threads(
        session.branch,
        guarded(function(threads, reason)
            if loading ~= generation then
                return
            end
            loading_generation = nil
            if load_again then
                load_again = false
                vim.schedule(M.load)
            end
            M.threads, M.missing_reason, M.open_counts = threads or {}, reason, {}
            for _, thread in ipairs(M.threads) do
                if not thread.resolved then
                    M.open_counts[thread.path] = (M.open_counts[thread.path] or 0) + 1
                end
            end
            mark_all()
            require("review.ui.panel").refresh()
        end)
    )
end)

M.start = guarded(function()
    M.stop()
    local options = config.options.forge
    -- By name from forge/integrations, or a class given.
    local class = type(options.integration) == "string"
            and require("review.forge.integrations." .. options.integration)
        or options.integration
    integration = class.new(vim.tbl_extend("force", options, {
        mock_file = options.mock_file or session.git_dir .. "/review/mock-forge.json",
    }))
    vim.api.nvim_create_autocmd("BufReadPost", {
        group = augroup,
        callback = guarded(function(args)
            mark(args.buf)
        end),
    })
    vim.api.nvim_create_autocmd({ "WinScrolled", "WinResized" }, {
        group = augroup,
        callback = guarded(function()
            if replying and vim.api.nvim_win_is_valid(replying.winid) then
                place_reply()
            end
            if viewing then
                refresh_view()
            end
        end),
    })
    vim.api.nvim_create_autocmd("CursorMoved", {
        group = augroup,
        callback = guarded(function()
            M.step_in()
        end),
    })
    -- Where the cursor starts, as CursorMoved only fires once it moves from where it last fired.
    local function remember_cursor(winid)
        local bufnr = vim.api.nvim_win_get_buf(winid)
        cursors[winid] = {
            bufnr = bufnr,
            line = vim.api.nvim_win_get_cursor(winid)[1],
            tick = vim.b[bufnr].changedtick,
        }
    end
    for _, winid in ipairs(vim.api.nvim_list_wins()) do
        remember_cursor(winid)
    end
    vim.api.nvim_create_autocmd({ "WinEnter", "BufEnter" }, {
        group = augroup,
        callback = guarded(function()
            remember_cursor(vim.api.nvim_get_current_win())
        end),
    })
    -- Boxes fit their window, like when the panel opens next to it.
    vim.api.nvim_create_autocmd("WinResized", {
        group = augroup,
        callback = guarded(function()
            for _, winid in ipairs(vim.api.nvim_list_wins()) do
                local bufnr = vim.api.nvim_win_get_buf(winid)
                if
                    drawn_widths[bufnr]
                    and drawn_widths[bufnr] ~= vim.api.nvim_win_get_width(winid)
                then
                    mark(bufnr)
                end
            end
        end),
    })
    -- For comments others post.
    local interval = options.refresh_interval or 0
    if interval > 0 then
        refresh_timer = vim.uv.new_timer()
        refresh_timer:start(interval * 1000, interval * 1000, vim.schedule_wrap(M.load))
    end
    M.load()
end)

local function close_reply()
    if replying and vim.api.nvim_win_is_valid(replying.winid) then
        vim.api.nvim_win_close(replying.winid, true)
    end
    replying = nil
end

local function close_view()
    local closing = viewing
    viewing = nil
    if closing and vim.api.nvim_win_is_valid(closing.winid) then
        vim.api.nvim_win_close(closing.winid, true)
    end
end

function M.stop()
    close_reply()
    close_view()
    cursors = {}
    generation = generation + 1
    load_again = false
    if refresh_timer then
        refresh_timer:close()
        refresh_timer = nil
    end
    vim.api.nvim_clear_autocmds({ group = augroup })
    for bufnr in pairs(rails_by_mark) do
        if vim.api.nvim_buf_is_valid(bufnr) then
            vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
        end
    end
    integration, M.threads, M.missing_reason, M.open_counts, rails_by_mark, texts_at =
        nil, {}, nil, {}, {}, {}
    M.drafts, M.edit_drafts, sending = {}, {}, {}
    for _, buf in pairs(text_buffers) do
        if vim.api.nvim_buf_is_valid(buf) then
            vim.api.nvim_buf_delete(buf, { force = true })
        end
    end
    text_buffers = {}
    if spinner.timer then
        spinner.timer:close()
        spinner.timer = nil
    end
    drawn_widths = {}
end

-- Shows the next frame of the sending icons on threads sending, in their marks and the view. Stops once none are.
local function next_frame()
    local icons = config.options.forge.sending_icons
    spinner.frame = spinner.frame % #icons + 1
    local spinning = false
    for bufnr, rails_by_id in pairs(rails_by_mark) do
        for mark_id, rails in pairs(rails_by_id) do
            for _, rail in ipairs(rails) do
                if sending_in(rail.thread) and vim.api.nvim_buf_is_valid(bufnr) then
                    spinning = true
                    local found = vim.api.nvim_buf_get_extmark_by_id(
                        bufnr,
                        namespace,
                        mark_id,
                        { details = true }
                    )
                    for row = rail.first_row, rail.first_row + rail.rows - 1 do
                        for _, chunk in ipairs(found[3] and found[3].virt_lines[row] or {}) do
                            if chunk[2] == "ReviewThreadSending" then
                                chunk[1] = icons[spinner.frame]
                            end
                        end
                    end
                    if found[3] then
                        vim.api.nvim_buf_set_extmark(bufnr, namespace, found[1], 0, {
                            id = mark_id,
                            virt_lines = found[3].virt_lines,
                            virt_lines_leftcol = true,
                        })
                    end
                end
            end
        end
        if viewing and viewing.bufnr == bufnr and spinning then
            refresh_view()
        end
    end
    if not spinning and spinner.timer then
        spinner.timer:close()
        spinner.timer = nil
    end
end

-- Starts the spinner, if not spinning.
function spin()
    if not spinner.timer then
        spinner.timer = vim.uv.new_timer()
        spinner.timer:start(100, 100, vim.schedule_wrap(guarded(next_frame)))
    end
end

-- Draws the buffer's threads again, like after its gutter changed width.
M.redraw = guarded(function(bufnr)
    if integration and vim.api.nvim_buf_is_loaded(bufnr) then
        mark(bufnr)
    end
end)

-- Shows or hides the marks.
M.toggle = guarded(function()
    M.shown = not M.shown
    if not M.shown then
        local parent = (replying or viewing or {}).parent
        close_reply()
        close_view()
        if parent and vim.api.nvim_win_is_valid(parent) then
            vim.api.nvim_set_current_win(parent)
        end
    end
    mark_all()
end)

function M.active()
    return integration ~= nil
end

-- The rails under the line of the buffer, and their mark id.
local function rails_on(bufnr, line)
    for _, found in
        ipairs(
            vim.api.nvim_buf_get_extmarks(bufnr, namespace, { line - 1, 0 }, { line - 1, -1 }, {})
        )
    do
        local rails = (rails_by_mark[bufnr] or {})[found[1]]
        if rails then
            return rails, found[1]
        end
    end
    return {}
end

-- The first thread under the line of the buffer.
function M.thread_at(bufnr, line)
    local rails = rails_on(bufnr, line)
    return rails[1] and rails[1].thread
end

-- Shows the thread on the cursor line.
M.show = guarded(function()
    local thread = M.thread_at(vim.api.nvim_get_current_buf(), vim.fn.line("."))
    if not thread then
        return warn(M.missing_reason or "No thread on this line")
    end
    require("review.ui.thread").show(thread)
end)

-- The thread's rail under the line, by the thread's id as threads load again, and its mark id.
local function rail_of(bufnr, line, thread)
    local rails, mark_id = rails_on(bufnr, line)
    for _, rail in ipairs(rails) do
        if rail.thread.id == thread.id then
            return rail, mark_id
        end
    end
end

-- The threads under the line, in the order they show.
local function threads_on(bufnr, line)
    return vim.tbl_map(function(rail)
        return rail.thread
    end, rails_on(bufnr, line))
end

-- The first and last screen rows, from 0, of the window's text.
local function text_rows(winid)
    local info = vim.fn.getwininfo(winid)[1]
    local first = info.winrow - 1 + info.winbar
    return first, first + info.height - 1
end

-- The screen row, from 0, of a row of the line's virtual lines, past its wrapped rows. Past the window's text rows
-- when the row is scrolled off them, nil when the line is further off above. Floats are placed on the editor by it,
-- as Neovim misplaces floats opened on windows not at the left, by bufpos or not. From the window's view rather than
-- screenpos, which waits for a redraw after scrolling.
local function screen_row(winid, line, mark_row)
    local view = vim.api.nvim_win_call(winid, vim.fn.winsaveview)
    local function fill_above(lnum)
        return vim.api.nvim_win_text_height(winid, { start_row = lnum - 1, end_row = lnum - 1 }).fill
    end
    -- Scrolled off the top into the line's virtual lines, which are the first above the next line.
    if line == view.topline - 1 then
        return text_rows(winid) + mark_row - 1 - (fill_above(line + 1) - view.topfill)
    elseif line < view.topline then
        return nil
    end
    -- From the top line's rows shown, to the line's last, without its virtual lines below.
    local rows = vim.api.nvim_win_text_height(
        winid,
        { start_row = view.topline - 1, end_row = line - 1 }
    ).all
    return text_rows(winid) + rows - (fill_above(view.topline) - view.topfill) - 1 + mark_row
end

-- Where the text written in the rail is: the comment's of the index, else the prompt's.
local function text_of(rail, comment)
    return rail and (comment and rail.texts[comment] or rail.prompt)
end

-- Where the reply goes, over its prompt after the rail, the prompt and their spaces, or the edit over its comment's
-- text. Hidden while its line is off screen.
local function reply_position()
    local text = text_of(rail_of(replying.bufnr, replying.line, replying.thread), replying.comment)
    local row = text and screen_row(replying.parent, replying.line, text.row)
    local top, bottom = text_rows(replying.parent)
    local col = vim.fn.win_screenpos(replying.parent)[2] - 1 + (text and text.col or 0)
    return {
        relative = "editor",
        row = row or 0,
        col = col,
        hide = row == nil or row < top or row > bottom,
    }
end

function place_reply()
    vim.api.nvim_win_set_config(replying.winid, reply_position())
end

-- Opens a float over the prompt of the thread under the line of the window, to write a reply in, or with a
-- comment's index, over the comment's text to edit it. Enter posts it. q, Esc or leaving keeps a reply's draft and
-- drops an edit. On q, Esc or Enter, then calls back, with the comment's index and where the cursor was in the text
-- on q or Esc. With a cursor, starts there by the key, like A, else at the end.
local function text_key(thread, comment)
    return thread.id .. ":" .. (comment or "reply")
end

-- The buffer to write the thread's comment of the index in, or its reply, with the text. Its first text is not a
-- change to undo, and later texts are.
local function text_buffer(thread, comment, text)
    local key, lines = text_key(thread, comment), vim.split(text, "\n")
    local buf = text_buffers[key]
    if buf and vim.api.nvim_buf_is_valid(buf) then
        if not vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), lines) then
            vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        end
        return buf
    end
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].filetype = "markdown"
    local undolevels = vim.bo[buf].undolevels
    vim.bo[buf].undolevels = -1
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].undolevels = undolevels
    text_buffers[key] = buf
    return buf
end

-- Drops the buffers of the thread's texts, or of the one by its key, with their undo.
local function drop_text_buffers(thread, key)
    for found, buf in pairs(text_buffers) do
        if (key and found == key) or (not key and vim.startswith(found, thread.id .. ":")) then
            text_buffers[found] = nil
            if vim.api.nvim_buf_is_valid(buf) then
                vim.api.nvim_buf_delete(buf, { force = true })
            end
        end
    end
end

-- Keeps the text written as the draft of the thread's comment of the index, or its reply. An edit's is not kept
-- unchanged or emptied.
local function keep_draft(thread, comment, text)
    if not comment then
        M.drafts[thread.id] = text ~= "" and text or nil
        return
    end
    local edit_drafts = M.edit_drafts[thread.id] or {}
    edit_drafts[comment] = text ~= thread.comments[comment].body and vim.trim(text) ~= "" and text
        or nil
    M.edit_drafts[thread.id] = edit_drafts
end

-- Sends the body of the thread's comment of the index as its edit, deleting it when empty, or as the thread's reply.
-- Spins while sending, and drops the draft once sent.
local function send(bufnr, thread, comment, body)
    -- Nothing to send, so not kept as a draft either.
    if
        (body == "" and not comment)
        or (comment and not changes(body, thread.comments[comment].body))
    then
        if comment then
            (M.edit_drafts[thread.id] or {})[comment] = nil
        else
            M.drafts[thread.id] = nil
        end
        return M.redraw(bufnr)
    end
    local posting = generation
    local sending_key = text_key(thread, comment)
    sending[sending_key] = (sending[sending_key] or 0) + 1
    spin()
    M.redraw(bufnr)
    local function posted(_, reason)
        if posting ~= generation then
            return
        end
        sending[sending_key] = sending[sending_key] - 1
        if reason then
            M.redraw(bufnr)
            return warn(reason)
        end
        if comment then
            (M.edit_drafts[thread.id] or {})[comment] = nil
            -- Its comments after it moved up, their drafts with them.
            if body == "" then
                drop_text_buffers(thread)
                local moved = {}
                for index, draft in pairs(M.edit_drafts[thread.id] or {}) do
                    moved[index > comment and index - 1 or index] = draft
                end
                M.edit_drafts[thread.id] = moved
            end
        else
            M.drafts[thread.id] = nil
            -- Posted, so no longer undone into a draft.
            drop_text_buffers(thread, text_key(thread))
        end
        M.load()
    end
    -- An emptied comment is deleted.
    if comment and body == "" then
        integration:delete(thread, comment, guarded(posted))
    elseif comment then
        integration:edit(thread, comment, body, guarded(posted))
    else
        integration:reply(thread, body, guarded(posted))
    end
end

local function open_reply(winid, bufnr, line, thread, on_close, comment, start)
    close_reply()
    -- As last loaded, like after an edit was saved.
    thread = (rail_of(bufnr, line, thread) or {}).thread or thread
    local original = comment and thread.comments[comment].body
    local edit_drafts = M.edit_drafts[thread.id] or {}
    replying = {
        bufnr = bufnr,
        thread = thread,
        parent = winid,
        line = line,
        comment = comment,
        original = original,
    }
    replying.body = comment and (edit_drafts[comment] or original)
    mark(bufnr)
    local text = text_of(rail_of(bufnr, line, thread), comment)
    local input = text_buffer(thread, comment, replying.body or M.drafts[thread.id] or "")
    -- Set again for this float.
    vim.api.nvim_clear_autocmds({ buffer = input })
    replying.winid = vim.api.nvim_open_win(
        input,
        true,
        vim.tbl_extend("force", reply_position(), {
            width = math.max(text.width, 1),
            height = math.max(vim.api.nvim_buf_line_count(input), 1),
            style = "minimal",
            -- Over the rail, rather than in 'winborder'.
            border = "none",
            zindex = 40,
        })
    )
    vim.wo[replying.winid].winhighlight = "Normal:ReviewThreadText"
    vim.wo[replying.winid].wrap = false
    local opened = replying
    local function close()
        if replying == opened then
            -- Kept, as TextChangedI waits for typed keys to run out.
            keep_draft(
                thread,
                comment,
                table.concat(vim.api.nvim_buf_get_lines(input, 0, -1, false), "\n")
            )
            -- Its own undo step, as the float closes before insert mode ends.
            vim.api.nvim_buf_call(input, function()
                vim.cmd("let &undolevels = &undolevels")
            end)
            close_reply()
            M.redraw(bufnr)
        end
    end
    local function close_and_return(cursor)
        close()
        if on_close then
            on_close(cursor)
        end
    end
    -- Its row and display column in the text. Leaving insert mode then moves it a character left, where it lands.
    local function draft_cursor()
        local row, col = unpack(vim.api.nvim_win_get_cursor(0))
        return {
            comment = comment,
            row = row,
            offset = vim.fn.strdisplaywidth(vim.api.nvim_get_current_line():sub(1, col)),
        }
    end
    -- The prompt grows with the draft, then the float. The thread says when it turns dirty or back.
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = input,
        callback = guarded(function()
            local was = { dirty(thread), statuses_of(thread) }
            local lines = vim.api.nvim_buf_get_lines(input, 0, -1, false)
            if comment then
                opened.body = table.concat(lines, "\n")
            else
                M.drafts[thread.id] = table.concat(lines, "\n")
            end
            if replying ~= opened then
                return
            end
            local grew = vim.api.nvim_win_get_height(opened.winid) ~= #lines
            -- Or a status changed, the thread's or the comments'.
            if grew or not vim.deep_equal(was, { dirty(thread), statuses_of(thread) }) then
                mark(bufnr)
            end
            if grew then
                vim.api.nvim_win_set_config(opened.winid, { height = #lines })
            end
        end),
    })
    vim.api.nvim_create_autocmd(
        "WinLeave",
        { buffer = input, once = true, callback = vim.schedule_wrap(close) }
    )
    -- Esc leaves from insert mode too, like a chat's box.
    vim.keymap.set({ "i", "n" }, "<Esc>", function()
        local cursor = draft_cursor()
        vim.cmd.stopinsert()
        close_and_return(cursor)
    end, { buffer = input })
    vim.keymap.set("n", "q", function()
        close_and_return(draft_cursor())
    end, { buffer = input })
    -- Enter posts, Ctrl-j is a new line.
    vim.keymap.set({ "i", "n" }, "<CR>", function()
        local body = vim.trim(table.concat(vim.api.nvim_buf_get_lines(input, 0, -1, false), "\n"))
        -- Back on the comment after an edit, else on the prompt.
        local cursor = comment and draft_cursor() or nil
        vim.cmd.stopinsert()
        close_and_return(cursor)
        send(bufnr, thread, comment, body)
    end, { buffer = input })
    if start then
        local row = math.min(start.row, vim.api.nvim_buf_line_count(input))
        local col =
            vim.fn.virtcol2col(replying.winid, row, math.min(start.offset, vim.v.maxcol - 1) + 1)
        vim.api.nvim_win_set_cursor(replying.winid, { row, math.max(col - 1, 0) })
        -- Before keys typed after it, like the motion of dw.
        vim.api.nvim_feedkeys(start.key, "ni", false)
    else
        vim.cmd.startinsert({ bang = true })
    end
end

-- Opens a float over the prompt of the thread on the cursor line to write a reply in.
M.reply = guarded(function()
    local winid, bufnr, line =
        vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local thread = M.thread_at(bufnr, line)
    if not thread then
        return warn(M.missing_reason or "No thread on this line")
    end
    open_reply(winid, bufnr, line, thread)
end)

-- Stepping into threads: a float over the thread, like its virtual lines, that the cursor moves through.

local view_namespace = vim.api.nvim_create_namespace("review_thread_view")

-- Draws the thread's rows into the view, like its virtual lines. Nil when the thread is gone, else its rows and rail.
local function fill_view()
    local rail, mark_id = rail_of(viewing.bufnr, viewing.line, viewing.thread)
    if not rail then
        return nil
    end
    -- As last loaded, like after an edit was saved.
    viewing.thread = rail.thread
    local virt_lines = vim.api.nvim_buf_get_extmark_by_id(
        viewing.bufnr,
        namespace,
        mark_id,
        { details = true }
    )[3].virt_lines
    local lines, highlights = {}, {}
    -- Where each row's rail ends, found by its highlight, as the gutter's sign can look the same.
    viewing.rail_ends = {}
    for row, chunks in
        ipairs(vim.list_slice(virt_lines, rail.first_row, rail.first_row + rail.rows - 1))
    do
        local text = ""
        for _, chunk in ipairs(chunks) do
            local group = type(chunk[2]) == "table" and chunk[2][2]
            if not viewing.rail_ends[row] and type(group) == "string" and group:match("Rail$") then
                viewing.rail_ends[row] = #text + #chunk[1]
            end
            if chunk[2] then
                table.insert(highlights, { row - 1, #text, #text + #chunk[1], chunk[2] })
            end
            text = text .. chunk[1]
        end
        lines[row] = text
    end
    vim.bo[viewing.view_buf].modifiable = true
    vim.api.nvim_buf_set_lines(viewing.view_buf, 0, -1, false, lines)
    vim.bo[viewing.view_buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(viewing.view_buf, view_namespace, 0, -1)
    for _, highlight in ipairs(highlights) do
        local row, first, last, group = unpack(highlight)
        vim.api.nvim_buf_set_extmark(
            viewing.view_buf,
            view_namespace,
            row,
            first,
            { end_col = last, hl_group = group }
        )
    end
    return #lines, rail
end

-- Over the thread, from the window's first column. Hidden while its line is off screen.
-- Only its rows in the window, also returning how many are scrolled off above it.
local function view_position(rows, rail)
    local first = screen_row(viewing.parent, viewing.line, rail.first_row)
    local top, bottom = text_rows(viewing.parent)
    local skipped = first and math.max(top - first, 0) or 0
    local shown = first and math.min(rows, bottom - first + 1) - skipped or 0
    return {
        relative = "editor",
        row = shown > 0 and first + skipped or 0,
        col = vim.fn.win_screenpos(viewing.parent)[2] - 1,
        width = vim.api.nvim_win_get_width(viewing.parent),
        height = math.max(shown, 1),
        hide = shown < 1,
    },
        skipped
end

-- Shows the view's rows from the first in the window, the cursor kept on them.
local function scroll_view(position, skipped)
    if position.hide then
        return
    end
    local row = vim.api.nvim_win_get_cursor(viewing.winid)[1]
    local shown_row = math.min(math.max(row, skipped + 1), skipped + position.height)
    if shown_row ~= row then
        vim.api.nvim_win_set_cursor(
            viewing.winid,
            { shown_row, vim.api.nvim_win_get_cursor(viewing.winid)[2] }
        )
    end
    vim.api.nvim_win_call(viewing.winid, function()
        vim.fn.winrestview({ topline = skipped + 1 })
    end)
end

function refresh_view()
    if not vim.api.nvim_win_is_valid(viewing.parent) then
        return close_view()
    end
    local rows, rail = fill_view()
    if not rows then
        return close_view()
    end
    local position, skipped = view_position(rows, rail)
    vim.api.nvim_win_set_config(viewing.winid, position)
    scroll_view(position, skipped)
    mark_editable()
end

-- The screen row of the view's cursor, past the window when scrolled off it.
function cursor_screen_row()
    local rail = rail_of(viewing.bufnr, viewing.line, viewing.thread)
    return rail
        and screen_row(
            viewing.parent,
            viewing.line,
            rail.first_row + vim.api.nvim_win_get_cursor(viewing.winid)[1] - 1
        )
end

-- Scrolls the code's window to put the row of the thread's rows, from 1, at the window's row, from 0, as near as it
-- goes. Set as a view, as Ctrl-y jumps past virtual lines above the top line once they fill the window.
function scroll_row_to(view_row, window_row)
    local winid, line = viewing.parent, viewing.line
    local rail = rail_of(viewing.bufnr, line, viewing.thread)
    -- The thread's rows are the first of the virtual lines above the next line.
    local mark_row = rail.first_row + view_row - 1
    local line_rows =
        vim.api.nvim_win_text_height(winid, { start_row = line - 1, end_row = line - 1 })
    local fill = vim.api.nvim_win_text_height(winid, { start_row = line, end_row = line }).fill
    local line_top = window_row - mark_row - (line_rows.all - line_rows.fill) + 1
    local topfill = window_row - mark_row + 1 + fill
    local height = vim.api.nvim_win_get_height(winid)
    local most = math.min(fill, height - 1)
    -- Past the most, the row is either higher with the most, or lower with the line at the top: the nearer in the
    -- window.
    if topfill > most and line_top < 0 then
        local higher = window_row - (topfill - most)
        local lower = mark_row + line_rows.all - line_rows.fill - 1
        if higher >= 0 and (lower > height - 1 or window_row - higher <= lower - window_row) then
            topfill = most
        else
            line_top = 0
        end
    end
    vim.api.nvim_win_call(winid, function()
        if line_top >= 0 or line == vim.api.nvim_buf_line_count(viewing.bufnr) then
            line_top = math.max(line_top, 0)
            -- The line shows, the rows above it scrolled in.
            vim.fn.winrestview({ topline = line, topfill = 0, lnum = line })
            if line_top > 0 then
                vim.cmd("normal! " .. line_top .. vim.keycode("<C-y>"))
            end
            return
        end
        vim.fn.winrestview({ topline = line + 1, topfill = math.max(topfill, 0), lnum = line + 1 })
        if topfill < 0 then
            vim.cmd("normal! " .. -topfill .. vim.keycode("<C-e>"))
        end
    end)
end

-- Scrolls the code's window to show the view's cursor, like the cursor moving past the window's edge.
function keep_cursor_shown()
    local row = cursor_screen_row()
    if row then
        local top, bottom = text_rows(viewing.parent)
        local view_row = vim.api.nvim_win_get_cursor(viewing.winid)[1]
        if row < top then
            scroll_row_to(view_row, 0)
        elseif row > bottom then
            scroll_row_to(view_row, bottom - top)
        end
    end
end

-- Puts the cursor on the line of the window, without stepping into a thread for it.
local function go_to_line(winid, line)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    line = math.max(math.min(line, vim.api.nvim_buf_line_count(bufnr)), 1)
    cursors[winid] = { bufnr = bufnr, line = line, tick = vim.b[bufnr].changedtick }
    vim.api.nvim_set_current_win(winid)
    vim.api.nvim_win_set_cursor(winid, { line, vim.api.nvim_win_get_cursor(winid)[2] })
end

local open_view

-- Leaves the thread down or up, for the thread next to it under the same line, or the lines around it.
local function step_out(down)
    local left = viewing
    local threads = threads_on(left.bufnr, left.line)
    for i, thread in ipairs(threads) do
        if thread.id == left.thread.id and threads[i + (down and 1 or -1)] then
            return open_view(
                left.parent,
                left.bufnr,
                left.line,
                threads[i + (down and 1 or -1)],
                not down
            )
        end
    end
    close_view()
    go_to_line(left.parent, down and left.line + 1 or left.line)
end

-- The editable text nearest the view's cursor, of our comments and the prompt: the comment's index, nil for the
-- prompt, how far it is, and where in a comment the cursor goes by the key: where it is when on it, else at the
-- start of text below it or the end of text above it.
local function nearest_editable(key)
    local rail = rail_of(viewing.bufnr, viewing.line, viewing.thread)
    local view_row, view_col = unpack(vim.api.nvim_win_get_cursor(viewing.winid))
    local mark_row = rail.first_row + view_row - 1
    local column = vim.fn.virtcol({ view_row, view_col + 1 }, false, viewing.winid) - 1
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
            start = comment and start,
            first_row = first_row,
            last_row = last_row,
            mark_row = comment and first_row or text.row,
        }
    end
    for i, text in ipairs(rail.texts) do
        if viewing.thread.comments[i].author == integration.author then
            consider(i, text, text.row + text.rows - 1)
        end
    end
    consider(nil, rail.prompt, rail.first_row + rail.rows - 1)
    return nearest
end

-- Undoes, or redoes, the changes of what i goes to by the count, keeping the text as its draft.
local function undo_marked(redo)
    local nearest, thread = nearest_editable("i"), viewing.thread
    local buf = text_buffers[text_key(thread, nearest.comment)]
    local tree = buf and vim.api.nvim_buf_is_valid(buf) and vim.fn.undotree(buf)
    if not tree or (redo and tree.seq_cur >= tree.seq_last) or (not redo and tree.seq_cur == 0) then
        return warn(redo and "Nothing to redo" or "Nothing to undo")
    end
    local count = vim.v.count1
    -- Not :undo N, which goes to change N.
    vim.api.nvim_buf_call(buf, function()
        for _ = 1, count do
            vim.cmd(redo and "silent redo" or "silent undo")
        end
    end)
    keep_draft(
        thread,
        nearest.comment,
        table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    )
    mark(viewing.bufnr)
end

local editable_namespace = vim.api.nvim_create_namespace("review_thread_editable")

-- Marks what i goes to, a comment's header too but not the row above the prompt, in the cell against the rail.
function mark_editable()
    vim.api.nvim_buf_clear_namespace(viewing.view_buf, editable_namespace, 0, -1)
    local nearest = nearest_editable("i")
    local first_row = rail_of(viewing.bufnr, viewing.line, viewing.thread).first_row
    local group = viewing.thread.resolved and "ReviewThreadResolved" or "ReviewThread"
    for mark_row = nearest.mark_row, nearest.last_row do
        local row = mark_row - first_row
        local rail_end = viewing.rail_ends[row + 1]
        if rail_end then
            vim.api.nvim_buf_set_extmark(viewing.view_buf, editable_namespace, row, rail_end, {
                virt_text = {
                    { config.options.forge.editable_mark, { group, "ReviewThreadEditable" } },
                },
                virt_text_pos = "overlay",
            })
        end
    end
end

-- Writes in the editable text nearest the cursor by the key, editing our comment or replying. With only_edit, only
-- on our comment's text.
local function write_from_view(key, only_edit)
    local left = viewing
    local nearest = nearest_editable(key)
    local comment, start = nearest.comment, nearest.start
    -- Quietly, as a warning would get in the way.
    if only_edit and not (comment and nearest.start.on_text) then
        return
    end
    close_view()
    vim.api.nvim_set_current_win(left.parent)
    open_reply(left.parent, left.bufnr, left.line, left.thread, function(cursor)
        open_view(left.parent, left.bufnr, left.line, left.thread, true, cursor)
    end, comment, start)
end

-- Opens the view on the thread under the line of the window, the cursor on its first row or its prompt, or where
-- the cursor was in a draft or comment, as far as the thread shows the same.
function open_view(parent, bufnr, line, thread, at_prompt, draft_cursor)
    close_view()
    local view_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[view_buf].bufhidden = "wipe"
    viewing = { parent = parent, bufnr = bufnr, line = line, thread = thread, view_buf = view_buf }
    local rows, rail = fill_view()
    if not rail then
        viewing = nil
        return vim.api.nvim_buf_delete(view_buf, { force = true })
    end
    local position, skipped = view_position(rows, rail)
    viewing.winid = vim.api.nvim_open_win(
        view_buf,
        true,
        vim.tbl_extend("force", position, {
            style = "minimal",
            border = "none",
            zindex = 30,
        })
    )
    local winid = viewing.winid
    -- Scrolled by the code's window.
    vim.wo[winid].scrolloff = 0
    -- The code's cursor on the thread's line, for its cursorline.
    cursors[parent] = { bufnr = bufnr, line = line, tick = vim.b[bufnr].changedtick }
    -- Unless scrolled off, as the code would scroll back to it.
    if vim.fn.screenpos(parent, line, 1).row ~= 0 then
        vim.api.nvim_win_set_cursor(parent, { line, vim.api.nvim_win_get_cursor(parent)[2] })
    end
    vim.wo[winid].winhighlight = "NormalFloat:Normal"
    vim.wo[winid].wrap = false
    -- On the text, after the gutter, the rail and its space.
    local first_text = rail.texts[1] or rail.prompt
    local start_row = at_prompt and rows or 1
    vim.api.nvim_win_set_cursor(
        winid,
        { start_row, math.max(vim.fn.virtcol2col(winid, start_row, first_text.col + 1) - 1, 0) }
    )
    local text = draft_cursor and text_of(rail, draft_cursor.comment)
    if draft_cursor and text then
        local row = math.min(text.row - rail.first_row + draft_cursor.row, rows)
        local col = vim.fn.virtcol2col(winid, row, text.col + draft_cursor.offset + 1)
        vim.api.nvim_win_set_cursor(winid, { row, math.max(col - 1, 0) })
        -- Leaving insert mode then moves it a character left, but like in code not past the start of the text.
        vim.schedule(function()
            if not (viewing and viewing.winid == winid and vim.api.nvim_win_is_valid(winid)) then
                return
            end
            local cursor = vim.api.nvim_win_get_cursor(winid)
            if vim.fn.virtcol({ cursor[1], cursor[2] + 1 }, false, winid) - 1 < text.col then
                vim.api.nvim_win_set_cursor(winid, {
                    cursor[1],
                    math.max(vim.fn.virtcol2col(winid, cursor[1], text.col + 1) - 1, 0),
                })
            end
        end)
    end
    keep_cursor_shown()
    refresh_view()
    if not viewing then
        return
    end
    local function map(keys, fn)
        for _, key in ipairs(keys) do
            vim.keymap.set("n", key, guarded(fn), { buffer = view_buf, nowait = true })
        end
    end
    map({ "j", "<Down>" }, function()
        if vim.fn.line(".") + vim.v.count1 > vim.fn.line("$") then
            return step_out(true)
        end
        vim.cmd("normal! " .. vim.v.count1 .. "j")
        keep_cursor_shown()
        refresh_view()
    end)
    map({ "k", "<Up>" }, function()
        if vim.fn.line(".") - vim.v.count1 < 1 then
            return step_out(false)
        end
        vim.cmd("normal! " .. vim.v.count1 .. "k")
        keep_cursor_shown()
        refresh_view()
    end)
    -- Esc stays, like after leaving a reply with it.
    map({ "q" }, function()
        local left = viewing
        close_view()
        go_to_line(left.parent, left.line)
    end)
    for _, key in ipairs({ "i", "a", "I", "A", "o", "O" }) do
        map({ key }, function()
            write_from_view(key)
        end)
    end
    -- Sends what is marked, like Enter in the edit, when it has a draft.
    map({ "<CR>" }, function()
        local nearest, thread = nearest_editable("i"), viewing.thread
        local draft = nearest.comment and (M.edit_drafts[thread.id] or {})[nearest.comment]
            or (not nearest.comment and M.drafts[thread.id])
        if draft then
            send(viewing.bufnr, thread, nearest.comment, vim.trim(draft))
        end
    end)
    map({ "u" }, function()
        undo_marked(false)
    end)
    map({ "<C-r>" }, function()
        undo_marked(true)
    end)
    -- Changes in normal mode, like dw or dd, edit ours, the rest of the keys typed in the edit.
    for _, key in ipairs({
        "d",
        "c",
        "x",
        "X",
        "s",
        "S",
        "r",
        "R",
        "D",
        "C",
        "p",
        "P",
        "J",
        "~",
        "<",
        ">",
    }) do
        map({ key }, function()
            write_from_view((vim.v.count > 0 and vim.v.count or "") .. key, true)
        end)
    end
    -- The thread has no lines to scroll, so these scroll the code, which it follows. These put the cursor's row
    -- where they would a line's, from any row of the thread. With a count, they are for a line of the code.
    local where = {
        zz = "middle",
        ["z."] = "middle",
        zt = "top",
        ["z<CR>"] = "top",
        zb = "bottom",
        ["z-"] = "bottom",
    }
    -- Scrolled off screen, the cursor goes to the code.
    for _, key in ipairs({ "zz", "zt", "zb", "z<CR>", "z.", "z-", "<C-e>", "<C-y>" }) do
        map({ key }, function()
            local left, count = viewing, vim.v.count > 0 and vim.v.count or ""
            local row, view_row = cursor_screen_row(), vim.api.nvim_win_get_cursor(left.winid)[1]
            local top, bottom = text_rows(left.parent)
            local steps = ({ ["<C-e>"] = -1, ["<C-y>"] = 1 })[key]
            if where[key] and count == "" and row then
                local height = bottom - top
                scroll_row_to(
                    view_row,
                    ({ top = 0, middle = math.floor(height / 2), bottom = height })[where[key]]
                )
            elseif steps and row then
                -- The cursor then kept in the window, like in code.
                scroll_row_to(view_row, row - top + steps * (count == "" and 1 or count))
            else
                vim.api.nvim_win_call(left.parent, function()
                    vim.cmd("normal! " .. count .. vim.keycode(key))
                end)
            end
            refresh_view()
            if viewing and vim.api.nvim_win_get_config(viewing.winid).hide then
                close_view()
                go_to_line(left.parent, vim.api.nvim_win_get_cursor(left.parent)[1])
            end
        end)
    end
    -- These move the cursor through the code, so they run there.
    for _, key in ipairs({ "<C-d>", "<C-u>", "<C-f>", "<C-b>" }) do
        map({ key }, function()
            local left, count = viewing, vim.v.count > 0 and vim.v.count or ""
            close_view()
            go_to_line(left.parent, left.line)
            vim.cmd("normal! " .. count .. vim.keycode(key))
        end)
    end
    mark_editable()
    vim.api.nvim_create_autocmd(
        "CursorMoved",
        { buffer = view_buf, callback = guarded(mark_editable) }
    )
    -- Leaving it another way, like with the mouse, closes it.
    vim.api.nvim_create_autocmd("WinLeave", {
        buffer = view_buf,
        once = true,
        callback = vim.schedule_wrap(function()
            if viewing and viewing.winid == winid and vim.api.nvim_get_current_win() ~= winid then
                close_view()
            end
        end),
    })
end

-- Steps into the thread the cursor moved past by a line, from its line or the line below it.
function M.step_in()
    local winid, bufnr, line =
        vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local before = cursors[winid]
    cursors[winid] = { bufnr = bufnr, line = line, tick = vim.b[bufnr].changedtick }
    if
        not before
        or before.bufnr ~= bufnr
        or before.tick ~= vim.b[bufnr].changedtick
        or vim.api.nvim_get_mode().mode ~= "n"
    then
        return
    end
    if line == before.line + 1 then
        local threads = threads_on(bufnr, before.line)
        if threads[1] then
            open_view(winid, bufnr, before.line, threads[1], false)
        end
    elseif line == before.line - 1 then
        local threads = threads_on(bufnr, line)
        if #threads > 0 then
            open_view(winid, bufnr, line, threads[#threads], true)
        end
    end
end

-- Every thread in the quickfix list, at its line now.
M.list = guarded(function()
    if #M.threads == 0 then
        return warn(M.missing_reason or "No threads")
    end
    local items, diffs_by_path = {}, {}
    for _, thread in ipairs(M.threads) do
        local path = cwd_path_of(thread.path)
        local bufnr = loaded_buffer(thread.path)
        local text
        if bufnr then
            text = buffer_text(bufnr)
        else
            local data = vim.uv.fs_stat(path) and table.concat(vim.fn.readfile(path, "b"), "\n")
            text = data and Text.new(data)
        end
        diffs_by_path[path] = diffs_by_path[path] or {}
        local line, outdated = nil, false
        if text then
            line, outdated = line_in(thread, text, diffs_by_path[path])
        end
        local tags = (outdated and "[outdated] " or "") .. (thread.resolved and "[resolved] " or "")
        local first = thread.comments[1]
        table.insert(items, {
            filename = path,
            lnum = line or thread.line,
            text = tags .. first.author .. ": " .. first_line(first.body),
        })
    end
    vim.fn.setqflist({}, " ", { title = "Review threads", items = items })
    vim.cmd.copen()
end)

return M
