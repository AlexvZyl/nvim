-- Threads drawn under their lines, each line's in one mark, and the statuses of what is written in them.
local config = require("review.config")
local locate = require("review.forge.locate")
local state = require("review.forge.state")
local layout = require("review.ui.threads.layout")
local screen = require("review.ui.threads.screen")
local cell = layout.cell

local M = {}

M.namespace = vim.api.nvim_create_namespace("review_threads")

-- The threads under each line, by mark id, by buffer. Each is its thread, its first row and rows in the mark, and
-- its reply prompt's and comments' texts: their rows in the mark, column and width.
local rails_by_mark = {}
-- The window width each buffer's threads fit, by buffer.
local drawn_widths = {}
-- Spins the status of threads sending, with its frame of the sending icons.
local spinner = require("shared.spinner").new({ rate = 150 })

local function width_of(chunks)
    local width = 0
    for _, chunk in ipairs(chunks) do
        width = width + vim.api.nvim_strwidth(chunk[1])
    end
    return width
end

-- Statuses

-- The status at the top right of a comment or the reply by its key and draft: spinning while sending, dirty while
-- changed and not sent, else none.
local function status_of(key, draft)
    local options = config.options.forge
    if state.drafts:is_sending(key) then
        spinner.frames = options.sending_icons
        return { cell(spinner:frame()), "ReviewThreadSending" }
    end
    return draft and { cell(options.dirty_icon), "ReviewThreadDirty" } or nil
end

-- What the layout of the thread's rail takes from its drafts, each read once, and their statuses.
local function drafted(thread)
    local Drafts = require("review.forge.drafts")
    local draft, edits = state.drafts:draft(thread), state.drafts:edits(thread)
    local statuses = { reply = status_of(Drafts.key(thread), draft) }
    for i in ipairs(thread.comments) do
        statuses[i] = status_of(Drafts.key(thread, i), edits[i])
    end
    return {
        draft = draft or "",
        edit_drafts = edits,
        statuses = statuses,
        synced = not (draft or next(edits) or state.drafts:sending_in(thread)),
        author = state.integration and state.integration.author,
    }
end

-- Marks

-- The threads of the buffer's file by line, with whether each is outdated, and the lines in order.
local function threads_by_line(bufnr)
    local repo_path = locate.repo_path_of(bufnr)
    local by_line, lines, text, diffs = {}, {}, nil, {}
    for _, thread in ipairs(vim.list_extend(vim.list_slice(state.threads), state.new_threads)) do
        local shown = config.options.forge.show_resolved or not thread.resolved
        if shown and thread.path == repo_path then
            text = text or locate.buffer_text(bufnr)
            local line, outdated = locate.line_in(thread, text, diffs)
            if line then
                line = math.min(line, vim.api.nvim_buf_line_count(bufnr))
                if not by_line[line] then
                    by_line[line] = {}
                    table.insert(lines, line)
                end
                table.insert(by_line[line], { thread = thread, outdated = outdated })
            end
        end
    end
    -- New threads come after the loaded ones.
    table.sort(lines)
    return by_line, lines
end

-- The thread's rail as virtual lines, with where its prompt's and comments' texts are.
local function rail(thread, outdated, bufnr, window_width)
    local open = state.open_thread
    -- The section open on this thread.
    local ours = open and open.bufnr == bufnr and open.thread.id == thread.id and open or nil
    return layout.rail(
        thread,
        vim.tbl_extend("force", drafted(thread), {
            window_width = window_width,
            outdated = outdated,
            active = ours and ours:active(),
            open_rows = ours and ours:rows(),
        })
    )
end

-- Draws the threads, each with whether it is outdated, under the line in one mark, or again in the mark of the id.
local function draw_line(bufnr, line, threads, id)
    local winid = vim.fn.win_findbuf(bufnr)[1] or vim.api.nvim_get_current_win()
    local window_width = vim.api.nvim_win_get_width(winid)
    drawn_widths[bufnr] = window_width
    local virt_lines, rails = {}, {}
    local rail_col = config.options.forge.rail_col
    for _, found in ipairs(threads) do
        -- Spinning again once shown, as hidden threads stop it.
        if state.drafts:sending_in(found.thread) then
            M.spin()
        end
        local rail_lines, prompt, texts, buttons =
            rail(found.thread, found.outdated, bufnr, window_width - rail_col)
        -- A border row above and below, from rail to rail, unless empty.
        local first_line = rail_lines[1]
        local thread_width = width_of(first_line) - width_of({ first_line[#first_line] })
        local function add_border(side)
            local cell_text = config.options.forge.border[side]
            if cell_text == "" then
                return
            end
            local group = found.thread.resolved and "ReviewThreadResolvedRail" or "ReviewThreadRail"
            local text =
                string.rep(cell_text, math.floor(thread_width / vim.api.nvim_strwidth(cell_text)))
            table.insert(virt_lines, {
                {
                    text .. string.rep(" ", thread_width - vim.api.nvim_strwidth(text)),
                    { "Normal", group },
                },
                first_line[#first_line],
            })
        end
        -- Where threads touch, without borders between them, a rule between the rails so each stands apart. A cell
        -- short of the right rail, as the left one sits at its cell's left edge, so the gaps match.
        local options = config.options.forge
        if #rails > 0 and options.border.top == "" and options.border.bottom == "" then
            local rail = options.rail
            local rail_width = vim.api.nvim_strwidth(rail.left .. rail.right)
            local group = found.thread.resolved and "ReviewThreadResolved" or "ReviewThread"
            table.insert(virt_lines, {
                { rail.left, { group, group .. "Rail" } },
                {
                    string.rep("─", thread_width - rail_width - 1) .. " ",
                    { group, group .. "Rail" },
                },
                { rail.right, { group, group .. "Rail" } },
                first_line[#first_line],
            })
        end
        add_border("top")
        local first_row = #virt_lines + 1
        vim.list_extend(virt_lines, rail_lines)
        add_border("bottom")
        local sections = vim.list_slice(texts)
        if prompt then
            table.insert(sections, prompt)
        end
        if buttons then
            table.insert(sections, buttons)
        end
        for _, text in ipairs(sections) do
            text.col = text.col + rail_col
            text.row = first_row + text.row - 1
            text.header_row = text.header_row and first_row + text.header_row - 1
        end
        table.insert(rails, {
            thread = found.thread,
            outdated = found.outdated,
            first_row = first_row,
            rows = #rail_lines,
            prompt = prompt,
            texts = texts,
            buttons = buttons,
        })
    end
    if rail_col > 0 then
        local lead = { string.rep(" ", rail_col), "Normal" }
        for _, row in ipairs(virt_lines) do
            table.insert(row, 1, lead)
        end
    end
    id = vim.api.nvim_buf_set_extmark(
        bufnr,
        M.namespace,
        line - 1,
        0,
        { id = id, virt_lines = virt_lines, virt_lines_leftcol = true }
    )
    rails_by_mark[bufnr][id] = rails
end

-- Marks each thread of the buffer's file at its line. Marks then move with edits.
function M.mark(bufnr)
    vim.api.nvim_buf_clear_namespace(bufnr, M.namespace, 0, -1)
    rails_by_mark[bufnr] = {}
    if not state.shown then
        -- Virtual lines cut off at a window's bottom stay drawn until the window is redrawn in full.
        for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
            vim.api.nvim__redraw({ win = winid, valid = false })
        end
        return
    end
    local by_line, lines = threads_by_line(bufnr)
    for _, line in ipairs(lines) do
        draw_line(bufnr, line, by_line[line])
    end
    if #lines > 0 then
        screen.map_code_keys(bufnr)
    end
    -- The thread open follows its thread, which an edit or a reload can move to another line.
    local open = state.open_thread
    if open and open.bufnr == bufnr then
        for _, line in ipairs(lines) do
            if M.rail_of(bufnr, line, open.thread) then
                open.line = line
            end
        end
        open:place()
    end
end

-- Draws again only the threads under the line, like while writing in one. With in_place, the open thread stays
-- where it is, as only a status changed.
function M.mark_line(bufnr, line, in_place)
    local rails, id = M.rails_on(bufnr, line)
    if not id then
        return M.mark(bufnr)
    end
    draw_line(bufnr, line, rails, id)
    if not in_place and state.open_thread and state.open_thread.bufnr == bufnr then
        state.open_thread:place()
    end
end

function M.mark_all()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) then
            M.mark(bufnr)
        end
    end
end

-- Draws the buffer's threads again, like after its gutter changed width.
function M.redraw(bufnr)
    if state.integration and vim.api.nvim_buf_is_loaded(bufnr) then
        M.mark(bufnr)
    end
end

-- Draws again the threads of buffers whose window changed width since, as they fit it.
function M.fit_windows()
    for _, winid in ipairs(vim.api.nvim_list_wins()) do
        local bufnr = vim.api.nvim_win_get_buf(winid)
        if drawn_widths[bufnr] and drawn_widths[bufnr] ~= vim.api.nvim_win_get_width(winid) then
            M.mark(bufnr)
        end
    end
end

-- Clears the marks, and stops the spinner.
function M.clear()
    for bufnr in pairs(rails_by_mark) do
        if vim.api.nvim_buf_is_valid(bufnr) then
            vim.api.nvim_buf_clear_namespace(bufnr, M.namespace, 0, -1)
        end
        screen.unmap_code_keys(bufnr)
    end
    rails_by_mark, drawn_widths = {}, {}
    spinner:stop()
end

-- Rails

-- The rails under the line of the buffer, and their mark id.
function M.rails_on(bufnr, line)
    local marks = vim.api.nvim_buf_get_extmarks(
        bufnr,
        M.namespace,
        { line - 1, 0 },
        { line - 1, -1 },
        {}
    )
    for _, found in ipairs(marks) do
        local rails = (rails_by_mark[bufnr] or {})[found[1]]
        if rails then
            return rails, found[1]
        end
    end
    return {}
end

-- The thread's rail under the line, by the thread's id as threads load again, and its mark id.
function M.rail_of(bufnr, line, thread)
    local rails, mark_id = M.rails_on(bufnr, line)
    for _, found in ipairs(rails) do
        if found.thread.id == thread.id then
            return found, mark_id
        end
    end
end

-- The threads under the line, in the order they show.
function M.threads_on(bufnr, line)
    return vim.tbl_map(function(found)
        return found.thread
    end, M.rails_on(bufnr, line))
end

-- The threads at the line, also while hidden, which leaves no rails.
function M.threads_at(bufnr, line)
    if state.shown then
        return M.threads_on(bufnr, line)
    end
    return vim.tbl_map(function(found)
        return found.thread
    end, threads_by_line(bufnr)[line] or {})
end

-- Where the text written in the rail is: the comment's of the index, "buttons" for the actions, else the prompt's.
function M.text_of(found, comment)
    if not found then
        return nil
    end
    if comment == "buttons" then
        return found.buttons
    end
    return comment and found.texts[comment] or found.prompt
end

-- Preview

local preview_namespace = vim.api.nvim_create_namespace("review_thread_preview")

local preview_highlights = vim.api.nvim_create_namespace("review_thread_preview_highlights")
local thread_groups = {
    "ReviewThread",
    "ReviewThreadText",
    "ReviewThreadHeader",
    "ReviewThreadResolved",
    "ReviewThreadResolvedHeader",
    "ReviewThreadSynced",
    "ReviewThreadUnsynced",
    "ReviewThreadDirty",
    "ReviewThreadSending",
    "ReviewThreadPlaceholder",
}

-- The window's Normal and the threads' groups on Normal's background, over a picker's darker one.
local function on_normal_background(winid)
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    vim.api.nvim_set_hl(preview_highlights, "Normal", normal)
    vim.api.nvim_set_hl(preview_highlights, "NormalFloat", normal)
    for _, group in ipairs(thread_groups) do
        local highlight = vim.api.nvim_get_hl(0, { name = group, link = false })
        highlight.bg = normal.bg
        vim.api.nvim_set_hl(preview_highlights, group, highlight)
    end
    vim.api.nvim_win_set_hl_ns(winid, preview_highlights)
end

-- Shows the thread located in the buffer of the window, like under its line.
function M.preview(bufnr, winid, found)
    on_normal_background(winid)
    local window = vim.wo[winid][0]
    window.number, window.relativenumber, window.signcolumn = false, false, "no"
    window.foldcolumn, window.statuscolumn = "0", ""
    local thread = found.thread
    local rows = layout.rail(
        thread,
        vim.tbl_extend("force", drafted(thread), {
            window_width = vim.api.nvim_win_get_width(winid) - vim.fn.getwininfo(winid)[1].textoff,
            full_width = true,
            bare = true,
            outdated = found.outdated,
        })
    )
    layout.write(bufnr, preview_namespace, rows)
end

-- Every thread of the buffer with its line, in the order they show.
function M.threads_in(bufnr)
    local threads = {}
    for _, found in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, M.namespace, 0, -1, {})) do
        for _, rail in ipairs((rails_by_mark[bufnr] or {})[found[1]] or {}) do
            table.insert(threads, { line = found[2] + 1, thread = rail.thread })
        end
    end
    return threads
end

-- Spinner

-- Shows the next frame of the sending icons, drawing the lines of threads sending again. Stops once none are.
local function next_frame()
    local spinning = false
    for bufnr, rails_by_id in pairs(rails_by_mark) do
        for mark_id, rails in pairs(rails_by_id) do
            for _, found in ipairs(rails) do
                if state.drafts:sending_in(found.thread) and vim.api.nvim_buf_is_valid(bufnr) then
                    spinning = true
                    local row =
                        vim.api.nvim_buf_get_extmark_by_id(bufnr, M.namespace, mark_id, {})[1]
                    if row then
                        draw_line(bufnr, row + 1, rails, mark_id)
                    end
                    break
                end
            end
        end
        if state.open_thread and state.open_thread.bufnr == bufnr and spinning then
            state.open_thread:place()
        end
    end
    if not spinning then
        spinner:stop()
    end
end

-- Starts the spinner from its first frame, if not spinning.
function M.spin()
    spinner.on_tick = state.guarded(next_frame)
    spinner:start()
end

return M
