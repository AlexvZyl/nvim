-- Threads of the branch's pull request, on the lines they are at now. Errors stop only this, not the review.
local config = require("review.config")
local Drafts = require("review.forge.drafts")
local locate = require("review.forge.locate")
local marks = require("review.ui.threads.marks")
local session = require("review.session")
local Session = require("review.ui.threads.session")
local state = require("review.forge.state")

-- Reads the state, like M.threads and M.shown.
local M = setmetatable({}, { __index = state })

local augroup = vim.api.nvim_create_augroup("review_forge", { clear = true })
local guarded, warn = state.guarded, state.warn

-- The generation of the load not back yet, as loads wait for it, and whether one was asked for meanwhile.
local loading_generation
local load_again = false
-- Called back by the next load to start, with its threads before they are drawn, or by one under way whose threads
-- have what it waits for.
local on_next_load = {}
-- Loads the threads again every refresh interval.
local refresh_timer

-- The review's base as a branch, as pull requests are into one: main for origin/main too. Nil for a tag, a commit
-- or what only points at a branch, like HEAD.
local function base_branch()
    local base_ref = session.base_ref
    local ref =
        vim.trim(require("review.git").run("rev-parse", "--symbolic-full-name", base_ref) or "")
    if ref ~= base_ref and not vim.endswith(ref, "/" .. base_ref) then
        return nil
    end
    return ref:match("^refs/heads/(.+)$") or ref:match("^refs/remotes/[^/]+/(.+)$")
end

-- The body without its last --- line and what is after it, like a bot's footer. Kept whole when that is all of it.
local function without_footer(body)
    local lines = vim.split(body, "\n", { plain = true })
    for i = #lines, 1, -1 do
        if lines[i]:match("^%s*%-%-%-+%s*$") then
            local kept = vim.trim(table.concat(lines, "\n", 1, i - 1))
            return kept ~= "" and kept or body
        end
    end
    return body
end

-- The body without HTML comments, like a bot's hidden data, nor the lines only they were on.
local function without_html_comments(body)
    local lines = vim.split(body:gsub("<!%-%-.-%-%->", "\0"), "\n", { plain = true })
    lines = vim.tbl_filter(function(line)
        return not line:match("^%s*%z[%z%s]*$")
    end, lines)
    return vim.trim((table.concat(lines, "\n"):gsub("%z", "")))
end

-- Loads the threads again, marking them. Calls back with them loaded, before they are drawn, from a load started
-- after this, or from one under way once has_it is true of its threads, as they may already have what was sent.
M.load = guarded(function(on_loaded, has_it)
    -- Stopped after an error.
    local integration = state.integration
    if not integration then
        return
    end
    table.insert(on_next_load, on_loaded and { call = on_loaded, has_it = has_it })
    -- A forge's process can take longer than the refresh interval. Then once more for what changed meanwhile.
    if loading_generation == state.generation then
        load_again = true
        return
    end
    local loading, callbacks = state.generation, on_next_load
    loading_generation, on_next_load = loading, {}
    -- Progress on the first load, as later ones refresh quietly, or on finding another pull request.
    local progress
    local loaded = guarded(function(threads, reason)
        if loading ~= state.generation then
            return
        end
        if progress then
            progress:done(not reason and "Loaded " .. (state.found or "threads") or nil)
        end
        state.checked = true
        loading_generation = nil
        if load_again then
            load_again = false
            vim.schedule(M.load)
        end
        -- Once, not on every load that finds none again.
        if reason and reason ~= state.missing_reason then
            warn(reason)
        end
        -- Without a line, like on a whole file, a thread has nowhere to show.
        state.threads = vim.tbl_filter(function(thread)
            return type(thread.line) == "number"
        end, threads or {})
        state.missing_reason, state.open_counts = reason, {}
        -- Without carriage returns, like the web page writes. Ours keep the rest, as an edit sends the whole body.
        for _, thread in ipairs(state.threads) do
            for _, comment in ipairs(thread.comments) do
                comment.body = comment.body:gsub("\r\n", "\n")
                if comment.author ~= state.integration.author then
                    local options = config.options.forge
                    if options.hide_html_comments then
                        comment.body = without_html_comments(comment.body)
                    end
                    if options.hide_footers then
                        comment.body = without_footer(comment.body)
                    end
                end
            end
        end
        if reason then
            state.found = nil
        end
        state.approved = not reason and state.integration.approved == true or false
        locate.forget_missing()
        for _, thread in ipairs(state.threads) do
            if not thread.resolved then
                state.open_counts[thread.path] = (state.open_counts[thread.path] or 0) + 1
            end
        end
        on_next_load = vim.tbl_filter(function(waiting)
            if waiting.has_it and waiting.has_it(state.threads) then
                table.insert(callbacks, waiting)
                return false
            end
            return true
        end, on_next_load)
        for _, waiting in ipairs(callbacks) do
            waiting.call()
        end
        marks.mark_all()
        require("review.ui.panel").refresh()
    end)
    local base = session.branch ~= "HEAD" and base_branch()
    if not base then
        local reason = "No threads: not between branches"
        -- Said once as info, not warned, as reviewing a commit is not a mistake.
        if reason ~= state.missing_reason then
            vim.notify(reason, vim.log.levels.INFO)
            state.missing_reason = reason
        end
        return loaded(nil, reason)
    end
    if not state.checked then
        local message = ("Finding %s → %s"):format(session.branch, base)
        progress = state.progress(message)
    end
    -- Once, not on every load of the same one.
    local found = guarded(function(name)
        if loading == state.generation and name ~= state.found then
            state.found = name
            if progress then
                progress:say("Loading " .. name)
            else
                progress = state.progress("Loading " .. name)
            end
        end
    end)
    local ok, err = pcall(integration.threads, integration, session.branch, base, loaded, found)
    if not ok then
        if progress then
            progress:done()
        end
        error(err, 0)
    end
end)

local function autocmd(events, callback)
    vim.api.nvim_create_autocmd(events, { group = augroup, callback = guarded(callback) })
end

-- Where the cursor starts, as CursorMoved only fires once it moves from where it last fired.
local function remember_cursor(winid)
    state.cursors[winid] = state.cursor_at(winid, vim.api.nvim_win_get_cursor(winid)[1])
end

M.start = guarded(function()
    M.stop()
    local options = config.options.forge
    -- By name from forge/integrations, or a class given.
    local class = type(options.integration) == "string"
            and require("review.forge.integrations." .. options.integration)
        or options.integration
    state.integration = class.new(vim.tbl_extend("force", options, {
        mock_file = options.mock_file or session.git_dir .. "/review/mock-forge.json",
    }))
    autocmd("BufReadPost", function(args)
        marks.mark(args.buf)
    end)
    autocmd({ "WinScrolled", "WinResized" }, function()
        -- The view to go back to on stepping into a thread, scrolled since the cursor last moved.
        local winid = vim.api.nvim_get_current_win()
        local cursor = state.cursors[winid]
        if cursor and cursor.line == vim.fn.line(".") then
            cursor.view = vim.fn.winsaveview()
        end
        if state.open_thread then
            state.open_thread:place()
        end
    end)
    autocmd("CursorMoved", Session.step_in)
    autocmd("OptionSet", Session.option_set)
    autocmd("BufWinEnter", Session.guard)
    autocmd("CmdlineLeave", Session.cmdline_leave)
    for _, winid in ipairs(vim.api.nvim_list_wins()) do
        remember_cursor(winid)
    end
    autocmd({ "WinEnter", "BufEnter" }, function()
        remember_cursor(vim.api.nvim_get_current_win())
    end)
    -- Also where CursorMoved did not fire, as it does not when the cursor goes where it last fired in the window, even
    -- in another buffer.
    autocmd("SafeState", function()
        local winid = vim.api.nvim_get_current_win()
        local cursor = state.cursors[winid]
        if
            not cursor
            or cursor.line ~= vim.fn.line(".")
            or cursor.bufnr ~= vim.api.nvim_get_current_buf()
        then
            remember_cursor(winid)
        end
    end)
    -- Threads fit their window, like when the panel opens next to it.
    autocmd("WinResized", marks.fit_windows)
    -- For comments others post.
    local interval = options.refresh_interval or 0
    if interval > 0 then
        refresh_timer = vim.uv.new_timer()
        refresh_timer:start(interval * 1000, interval * 1000, vim.schedule_wrap(M.load))
    end
    M.load()
end)

-- Drops the threads and what waits on them, like on a branch whose threads are not loaded yet.
function M.reset()
    if state.open_thread then
        state.open_thread:close()
    end
    state.generation = state.generation + 1
    -- Ended at once, not left spinning until what they wait on comes back for the old branch.
    for progress in pairs(state.progresses) do
        progress:done()
    end
    state.progresses = {}
    -- A class given in the options may not extend Integration.
    if state.integration and state.integration.cancel then
        state.integration:cancel()
    end
    load_again, on_next_load = false, {}
    marks.clear()
    locate.clear()
    state.drafts:wipe()
    state.threads, state.missing_reason, state.open_counts, state.found, state.approved =
        {}, nil, {}, nil, false
    state.checked = false
    state.drafts, state.new_threads = Drafts.new(), {}
end

function M.stop()
    M.reset()
    if refresh_timer then
        refresh_timer:close()
        refresh_timer = nil
    end
    vim.api.nvim_clear_autocmds({ group = augroup })
    state.integration, state.cursors = nil, {}
end

function M.active()
    return state.integration ~= nil
end

-- Draws the buffer's threads again, like after its gutter changed width.
M.redraw = guarded(marks.redraw)

M.jump = guarded(Session.jump)

-- Shows or hides the marks.
M.toggle = guarded(function()
    state.shown = not state.shown
    if not state.shown then
        local parent = (state.open_thread or {}).parent
        if state.open_thread then
            state.open_thread:close()
        end
        if parent and vim.api.nvim_win_is_valid(parent) then
            vim.api.nvim_set_current_win(parent)
        end
    end
    marks.mark_all()
end)

-- Shown again to write in one, as hidden threads have no window to write in.
local function show_hidden()
    if not state.shown then
        state.shown = true
        marks.mark_all()
    end
end

-- The thread the cursor is in, else the first under its line, or warns why there is none.
local function thread_on_cursor_line()
    local open = state.open_thread
    if open and vim.api.nvim_get_current_win() == open.winid then
        return open.thread
    end
    local thread = marks.threads_at(vim.api.nvim_get_current_buf(), vim.fn.line("."))[1]
    if not thread then
        warn(state.missing_reason or "No thread on this line")
    end
    return thread
end

-- Shows the thread on the cursor line.
M.show = guarded(function()
    local thread = thread_on_cursor_line()
    if thread then
        require("review.ui.threads.layout").show(thread)
    end
end)

-- Writes the reply of the thread the cursor is in, or else on its line.
M.reply = guarded(function()
    show_hidden()
    local open = state.open_thread
    if open and vim.api.nvim_get_current_win() == open.winid then
        open:focus(nil, true)
    else
        local thread = thread_on_cursor_line()
        if not thread then
            return
        end
        local winid, bufnr = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
        Session.open(winid, bufnr, vim.fn.line("."), thread, nil, true)
    end
    -- Not in the code, when no thread opened.
    if state.open_thread then
        vim.cmd.startinsert({ bang = true })
    end
end)

-- Starts a new thread under the cursor line, writing its first comment, at the line in HEAD, as forges
-- place threads at a commit. Left empty, the thread goes away.
M.comment = guarded(function()
    local winid, bufnr, line =
        vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local buffer, repo_path = require("review.ui.buffer").get(bufnr), locate.repo_path_of(bufnr)
    if not buffer or not repo_path then
        return warn("Not in the review")
    end
    local head_line = require("review.forge.anchor").old_line(buffer.from_head, line)
    if not head_line then
        return warn("Line not committed")
    end
    show_hidden()
    local thread = {
        id = "new:" .. repo_path .. ":" .. head_line,
        path = repo_path,
        line = head_line,
        commit = session.head_commit,
        resolved = false,
        comments = {},
        new = true,
    }
    local existing = vim.iter(state.new_threads):find(function(other)
        return other.id == thread.id
    end)
    if not existing then
        table.insert(state.new_threads, thread)
        marks.mark(bufnr)
    end
    Session.open(winid, bufnr, line, existing or thread, nil, true)
    -- Not in the code, when no thread opened.
    if state.open_thread then
        vim.cmd.startinsert({ bang = true })
    end
end)

local review_events =
    { comment = "COMMENT", approve = "APPROVE", request_changes = "REQUEST_CHANGES" }

-- Submits our pending review as the event, by default comment, then loads its threads, as they are no longer pending.
M.submit = guarded(function(event, body)
    if config.options.forge.comment_mode ~= "review" or not state.integration.submit then
        return warn('Needs comment_mode = "review"')
    end
    event = event or "comment"
    if not review_events[event] then
        return warn("Unknown event: " .. event)
    end
    local submitting = state.generation
    local progress = state.progress("Submitting " .. event)
    local ok, err = pcall(
        state.integration.submit,
        state.integration,
        review_events[event],
        body or "",
        guarded(function(submitted, reason)
            if submitting ~= state.generation then
                return
            end
            if not submitted then
                return progress:done(reason, vim.log.levels.WARN)
            end
            progress:done("Submitted " .. event)
            M.load()
        end)
    )
    if not ok then
        progress:done()
        error(err, 0)
    end
end)

M.approve = guarded(function(body)
    if not state.integration.approve then
        return warn("Approving unsupported")
    end
    local approving = state.generation
    local target = state.found and " " .. state.found or ""
    local progress = state.progress("Approving" .. target)
    local ok, err = pcall(
        state.integration.approve,
        state.integration,
        body or "",
        guarded(function(approved, reason)
            if approving ~= state.generation then
                return
            end
            if not approved then
                return progress:done(reason, vim.log.levels.WARN)
            end
            state.approved = true
            require("review.ui.panel").refresh()
            progress:done("Approved" .. target)
            M.load()
        end)
    )
    if not ok then
        progress:done()
        error(err, 0)
    end
end)

-- Every thread with its file from the cwd, its line now and the line's code, whether it is outdated, its label, and
-- whether its file is gone from disk.
function M.located()
    -- Each file read and diffed once, for all its threads.
    local located, texts, gone, diffs_by_path = {}, {}, {}, {}
    for _, thread in ipairs(state.threads) do
        if texts[thread.path] == nil then
            gone[thread.path] = not vim.uv.fs_stat(locate.cwd_path_of(thread.path))
            texts[thread.path] = locate.current_text(thread.path)
                or locate.gone_text(thread.path, thread.commit)
                or false
        end
        local text = texts[thread.path] or nil
        diffs_by_path[thread.path] = diffs_by_path[thread.path] or {}
        local line, outdated = nil, false
        if text then
            line, outdated = locate.line_in(thread, text, diffs_by_path[thread.path])
        end
        local tags = (outdated and "[outdated] " or "") .. (thread.resolved and "[resolved] " or "")
        local first = thread.comments[1]
        table.insert(located, {
            thread = thread,
            path = locate.cwd_path_of(thread.path),
            line = line or thread.line,
            code = text and line and text:line(line) or "",
            outdated = outdated,
            gone = gone[thread.path],
            label = tags .. config.author_name(first.author) .. ": " .. first.body:match("^[^\n]*"),
        })
    end
    return located
end

-- Every thread in the quickfix list, at its line now.
M.list = guarded(function()
    if #state.threads == 0 then
        return warn(state.missing_reason or "No threads")
    end
    local items = vim.tbl_map(function(found)
        local bufnr = found.gone
            and require("review.ui.deleted").open(found.thread.path, found.thread.commit)
        return {
            bufnr = bufnr,
            filename = not bufnr and found.path or nil,
            lnum = found.line,
            text = found.label,
        }
    end, M.located())
    vim.fn.setqflist({}, " ", { title = "Review threads", items = items })
    vim.cmd.copen()
end)

-- Opens the thread's file in the window and steps into the thread, or goes to its line when threads are hidden. A
-- file gone from disk opens read-only, as git has it.
M.open = guarded(function(found)
    if found.gone then
        vim.api.nvim_win_set_buf(
            0,
            require("review.ui.deleted").open(found.thread.path, found.thread.commit)
        )
    else
        vim.cmd.edit(vim.fn.fnameescape(found.path))
    end
    Session.step_to(vim.api.nvim_get_current_win(), found.thread, found.line)
end)

return M
