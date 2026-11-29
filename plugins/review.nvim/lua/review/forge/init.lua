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
-- Threads by mark id, by buffer.
local threads_by_mark = {}
-- Each mark's reply prompt, its row and text width, by mark id, by buffer.
local prompts_by_mark = {}
-- The open reply: its window, the thread, its line and buffer, and the window it is over.
local replying
-- Moves the reply with its line, defined with the reply.
local place_reply
-- The window width each buffer's boxes fit, by buffer.
local drawn_widths = {}
-- Each file at a commit, by "commit:path", false when git has none. Threads of a file share commits.
local texts_at = {}
-- Callbacks of a stopped forge are dropped.
local generation = 0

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

local function cwd_path_of(repo_path)
    return vim.startswith(repo_path, session.cwd_prefix) and repo_path:sub(#session.cwd_prefix + 1) or repo_path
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
    threads_by_mark[bufnr], prompts_by_mark[bufnr] = {}, {}
    if not M.shown then
        return
    end
    local repo_path = repo_path_of(bufnr)
    local text, diffs = nil, {}
    local window_width = vim.api.nvim_win_get_width(vim.fn.win_findbuf(bufnr)[1] or 0)
    drawn_widths[bufnr] = window_width
    for _, thread in ipairs(M.threads) do
        if thread.path == repo_path then
            text = text or buffer_text(bufnr)
            local line, outdated = line_in(thread, text, diffs)
            if line then
                line = math.min(line, vim.api.nvim_buf_line_count(bufnr))
                -- The rest of the row keeps the line's background, added or not.
                local line_group = require("review.ui.render").changed_lines(bufnr)[line]
                local options = config.options.forge
                local virt_lines, prompt = require("review.ui.thread").rail(thread, {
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
                    replying = replying ~= nil and replying.bufnr == bufnr and replying.thread == thread,
                })
                local id = vim.api.nvim_buf_set_extmark(bufnr, namespace, line - 1, 0, { virt_lines = virt_lines, virt_lines_leftcol = true })
                threads_by_mark[bufnr][id], prompts_by_mark[bufnr][id] = thread, prompt
            end
        end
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
                vim.notify("review.nvim threads stopped after an error, run :Review to resume:\n" .. message, vim.log.levels.ERROR)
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
    local loading = generation
    integration:threads(session.branch, guarded(function(threads, reason)
        if loading ~= generation then
            return
        end
        M.threads, M.missing_reason, M.open_counts = threads or {}, reason, {}
        for _, thread in ipairs(M.threads) do
            if not thread.resolved then
                M.open_counts[thread.path] = (M.open_counts[thread.path] or 0) + 1
            end
        end
        mark_all()
        require("review.ui.panel").refresh()
    end))
end)

M.start = guarded(function()
    M.stop()
    local options = config.options.forge
    integration = require("review.forge.integrations." .. options.integration).new(vim.tbl_extend("force", options, {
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
        end),
    })
    -- Boxes fit their window, like when the panel opens next to it.
    vim.api.nvim_create_autocmd("WinResized", {
        group = augroup,
        callback = guarded(function()
            for _, winid in ipairs(vim.api.nvim_list_wins()) do
                local bufnr = vim.api.nvim_win_get_buf(winid)
                if drawn_widths[bufnr] and drawn_widths[bufnr] ~= vim.api.nvim_win_get_width(winid) then
                    mark(bufnr)
                end
            end
        end),
    })
    M.load()
end)

local function close_reply()
    if replying and vim.api.nvim_win_is_valid(replying.winid) then
        vim.api.nvim_win_close(replying.winid, true)
    end
    replying = nil
end

function M.stop()
    close_reply()
    generation = generation + 1
    vim.api.nvim_clear_autocmds({ group = augroup })
    for bufnr in pairs(threads_by_mark) do
        if vim.api.nvim_buf_is_valid(bufnr) then
            vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
        end
    end
    integration, M.threads, M.missing_reason, M.open_counts, threads_by_mark, texts_at = nil, {}, nil, {}, {}, {}
    prompts_by_mark, M.drafts = {}, {}
    drawn_widths = {}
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
    mark_all()
end)

function M.active()
    return integration ~= nil
end

-- The thread on the line of the buffer, and its mark id.
function M.thread_at(bufnr, line)
    for _, found in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, namespace, { line - 1, 0 }, { line - 1, -1 }, {})) do
        local thread = (threads_by_mark[bufnr] or {})[found[1]]
        if thread then
            return thread, found[1]
        end
    end
end

-- Shows the thread on the cursor line.
M.show = guarded(function()
    local thread = M.thread_at(vim.api.nvim_get_current_buf(), vim.fn.line("."))
    if not thread then
        return warn(M.missing_reason or "No thread on this line")
    end
    require("review.ui.thread").show(thread)
end)

-- The screen row, from 0, of a row of the mark's virtual lines, past its line's wrapped rows and the marks before it
-- on the line. Nil when the line is off screen. Floats are placed on the editor by it, as Neovim misplaces floats
-- opened on windows not at the left, by bufpos or not.
local function screen_row(winid, bufnr, line, mark_id, mark_row)
    local line_row = vim.fn.screenpos(winid, line, 1).row
    if line_row == 0 then
        return nil
    end
    -- Without virtual lines above it, like deleted lines.
    local height = vim.api.nvim_win_text_height(winid, { start_row = line - 1, end_row = line - 1 })
    local row = line_row - 1 + height.all - height.fill - 1 + mark_row
    for _, found in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, namespace, { line - 1, 0 }, { line - 1, -1 }, { details = true })) do
        if found[1] < mark_id then
            row = row + #found[4].virt_lines
        end
    end
    return row
end

-- Where the reply goes, over its prompt after the rail, the prompt and their spaces. Hidden while its line is off
-- screen.
local function reply_position()
    local _, mark_id = M.thread_at(replying.bufnr, replying.line)
    local prompt = mark_id and prompts_by_mark[replying.bufnr][mark_id]
    local row = prompt and screen_row(replying.parent, replying.bufnr, replying.line, mark_id, prompt.row)
    local col = vim.fn.win_screenpos(replying.parent)[2] - 1 + 4
    return { relative = "editor", row = row or 0, col = col, hide = row == nil }
end

function place_reply()
    vim.api.nvim_win_set_config(replying.winid, reply_position())
end

-- Opens a float over the prompt of the thread on the cursor line to write a reply in. Enter in normal mode posts
-- it, q or leaving keeps the draft.
M.reply = guarded(function()
    local winid, bufnr, line = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local thread = M.thread_at(bufnr, line)
    if not thread then
        return warn(M.missing_reason or "No thread on this line")
    end
    close_reply()
    replying = { bufnr = bufnr, thread = thread, parent = winid, line = line }
    mark(bufnr)
    local _, mark_id = M.thread_at(bufnr, line)
    local input = vim.api.nvim_create_buf(false, true)
    vim.bo[input].bufhidden = "wipe"
    vim.bo[input].filetype = "markdown"
    vim.api.nvim_buf_set_lines(input, 0, -1, false, vim.split(M.drafts[thread.id] or "", "\n"))
    replying.winid = vim.api.nvim_open_win(input, true, vim.tbl_extend("force", reply_position(), {
        width = math.max(prompts_by_mark[bufnr][mark_id].width, 1),
        height = math.max(vim.api.nvim_buf_line_count(input), 1),
        style = "minimal",
        zindex = 40,
    }))
    vim.wo[replying.winid].winhighlight = "Normal:ReviewThreadText"
    vim.wo[replying.winid].wrap = false
    local opened = replying
    local function close()
        if replying == opened then
            close_reply()
            M.redraw(bufnr)
        end
    end
    -- The prompt grows with the draft, then the float.
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = input,
        callback = guarded(function()
            local lines = vim.api.nvim_buf_get_lines(input, 0, -1, false)
            M.drafts[thread.id] = table.concat(lines, "\n")
            if replying == opened and vim.api.nvim_win_get_height(opened.winid) ~= #lines then
                mark(bufnr)
                vim.api.nvim_win_set_config(opened.winid, { height = #lines })
            end
        end),
    })
    vim.api.nvim_create_autocmd("WinLeave", { buffer = input, once = true, callback = vim.schedule_wrap(close) })
    vim.keymap.set("n", "q", close, { buffer = input })
    vim.keymap.set("n", "<CR>", function()
        local body = vim.trim(table.concat(vim.api.nvim_buf_get_lines(input, 0, -1, false), "\n"))
        close()
        if body == "" then
            return
        end
        local posting = generation
        integration:reply(thread, body, guarded(function(_, reason)
            if posting ~= generation then
                return
            end
            if reason then
                return warn(reason)
            end
            M.drafts[thread.id] = nil
            M.load()
        end))
    end, { buffer = input })
    vim.cmd.startinsert({ bang = true })
end)

-- Every thread in the quickfix list, at its line now.
M.list = guarded(function()
    if #M.threads == 0 then
        return warn(M.missing_reason or "No threads")
    end
    local items, diffs_by_path = {}, {}
    for _, thread in ipairs(M.threads) do
        local path = cwd_path_of(thread.path)
        local bufnr = vim.fn.bufnr(path)
        local text
        if bufnr ~= -1 and vim.api.nvim_buf_is_loaded(bufnr) then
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
