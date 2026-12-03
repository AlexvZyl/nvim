-- A thread's comments, on a rail of virtual lines under its line or in a float.
local M = {}

-- Rail

-- The most of the text's characters that fit the width, at least one. By cells, as wide characters take two.
function M.fit(text, width)
    local head = vim.fn.strcharpart(text, 0, width)
    while vim.fn.strdisplaywidth(head) > width and vim.fn.strchars(head) > 1 do
        head = vim.fn.strcharpart(head, 0, vim.fn.strchars(head) - 1)
    end
    return head
end

-- The text split into rows of at most the width, at words, with where each row starts: its line, and the bytes and
-- cells before it there. Lines that fit stay as they are, keeping code aligned.
local function wrap(text, width)
    local rows, starts = {}, {}
    for line, paragraph in ipairs(vim.split((text:gsub("\t", "    ")), "\n")) do
        local count = #rows
        local function add(first, last)
            table.insert(rows, paragraph:sub(first, last))
            local before = vim.fn.strdisplaywidth(paragraph:sub(1, first - 1))
            table.insert(starts, { line = line, col = first - 1, vcol = before })
        end
        if vim.fn.strdisplaywidth(paragraph) <= width then
            add(1, #paragraph)
        else
            local first, last
            for word_start, word_end in paragraph:gmatch("()%S+()") do
                if first and vim.fn.strdisplaywidth(paragraph:sub(first, word_end - 1)) > width then
                    add(first, last)
                    first = nil
                end
                first = first or word_start
                while vim.fn.strdisplaywidth(paragraph:sub(first, word_end - 1)) > width do
                    local head = M.fit(paragraph:sub(first, word_end - 1), width)
                    add(first, first + #head - 1)
                    first = first + #head
                end
                last = word_end - 1
            end
            if first then
                add(first, last)
            end
        end
        if #rows == count then
            add(1, 0)
        end
    end
    return rows, starts
end

-- The rows of the text written in a float over them, which wraps it itself, as many as it shows.
local function fit_rows(rows, starts, count)
    if not count then
        return rows, starts
    end
    rows, starts = vim.list_slice(rows, 1, count), vim.list_slice(starts, 1, count)
    for _ = #rows + 1, count do
        table.insert(rows, "")
        table.insert(starts, starts[#starts])
    end
    return rows, starts
end

-- An icon of one cell, a space when empty.
function M.cell(icon)
    return icon ~= "" and icon or " "
end

local function pad(text, width)
    return text .. string.rep(" ", width - vim.fn.strdisplaywidth(text))
end

-- The thread as virtual lines: the gutter, a rail of its comments under their authors, then the reply under ours.
-- Also returns where the reply's and each comment's texts are.
function M.rail(thread, layout)
    local options = require("review.config").options.forge
    local groups = thread.resolved
            and {
                rail = "ReviewThreadResolved",
                rail_fg = "ReviewThreadResolvedRail",
                header = "ReviewThreadResolvedHeader",
                text = "ReviewThreadResolved",
            }
        or {
            rail = "ReviewThread",
            rail_fg = "ReviewThreadRail",
            header = "ReviewThreadHeader",
            text = "ReviewThreadText",
        }
    local placeholder_group = "ReviewThreadPlaceholder"
    -- The rail's cell has Normal's background, as the rail is at its edge, then two spaces in the threads'.
    local rail = {
        { options.rail, { "Normal", groups.rail_fg } },
        { "  ", groups.rail },
    }
    -- On the first row of the text being written.
    local selected_rail = {
        rail[1],
        { M.cell(options.selected_icon), { groups.rail, "ReviewThreadEditable" } },
        { " ", groups.rail },
    }
    local thread_status = layout.synced and { M.cell(options.synced_icon), "ReviewThreadSynced" }
        or { M.cell(options.unsynced_icon), "ReviewThreadUnsynced" }
    -- At the right of a comment's header and of the reply's, before a space.
    local statuses = layout.statuses or {}
    local text_col = vim.fn.strdisplaywidth(options.rail .. "  ")
    local gutter_width = 0
    for _, chunk in ipairs(layout.gutter) do
        gutter_width = gutter_width + vim.fn.strdisplaywidth(chunk[1])
    end
    local text_width = layout.window_width - gutter_width
    -- The rail and its spaces before the text, and a space and the rail after it.
    local around_text = text_col + 1 + vim.fn.strdisplaywidth(options.rail)
    local room = text_width - around_text
    -- The text's columns of a thread's width.
    local function columns(width)
        return (width < 1 and math.floor(text_width * width) or width) - around_text
    end
    -- As wide as the window with full_width, like in a preview.
    local max_inner =
        math.max(math.min(layout.full_width and room or columns(options.max_width), room), 1)
    -- The thread's icon at the top left, by its state, and room for its status after it.
    local icon = thread.resolved and options.resolved_icon
        or layout.outdated and options.outdated_icon
        or options.thread_icon
    local top = { { icon, groups.header } }
    local top_width = vim.fn.strdisplaywidth(icon)
    -- Each comment as its header, then its lines.
    local editing = layout.editing or {}
    local full = layout.full_width or layout.replying or layout.editing ~= nil
    local comments, widest =
        {}, math.max(
            full and max_inner or math.min(columns(options.min_width), max_inner),
            -- Right after the rail, two cells before a header's text, with a space and the status.
            top_width
        )
    for i, comment in ipairs(thread.comments) do
        -- The time, then the name bold in the name's colour.
        local header = { { comment.author, groups.header } }
        if options.times and comment.time then
            table.insert(header, 1, {
                os.date(options.time_format, comment.time) .. " ",
                { groups.text, "ReviewThreadTime" },
            })
        end
        local header_width = 0
        for _, part in ipairs(header) do
            header_width = header_width + vim.fn.strdisplaywidth(part[1])
        end
        -- Room for the statuses, kept so the thread keeps its width, a space after the header.
        local room_width = header_width + 2
        local draft = editing.index ~= i and (layout.edit_drafts or {})[i]
        local body = editing.index == i and editing.body or draft or comment.body
        -- Emptied, it is to be deleted.
        local deleted = vim.trim(body) == ""
        local lines, starts = wrap(deleted and "Deleted" or body, max_inner)
        if editing.index == i then
            lines, starts = fit_rows(lines, starts, layout.open_rows)
        end
        comments[i] = {
            header = header,
            lines = lines,
            starts = starts,
            group = deleted and placeholder_group or groups.text,
        }
        widest = math.max(widest, room_width)
        for _, line in ipairs(comments[i].lines) do
            widest = math.max(widest, vim.fn.strdisplaywidth(line))
        end
    end
    -- The reply, like a comment: under our name, its draft or a placeholder.
    local empty_draft = (layout.draft or "") == ""
    local reply_lines, reply_starts = wrap(empty_draft and "Reply" or layout.draft, max_inner)
    if layout.replying then
        reply_lines, reply_starts = fit_rows(reply_lines, reply_starts, layout.open_rows)
    end
    local reply = {
        header = { { layout.author or "you", groups.header } },
        lines = reply_lines,
        starts = reply_starts,
        group = empty_draft and placeholder_group or groups.text,
    }
    widest = math.max(widest, vim.fn.strdisplaywidth(reply.header[1][1]) + 2)
    for _, line in ipairs(reply.lines) do
        widest = math.max(widest, vim.fn.strdisplaywidth(line))
    end
    local inner = math.min(widest, max_inner)
    local rows = {}
    local function add(text, group, selected)
        table.insert(
            rows,
            vim.list_extend(
                { unpack(selected and selected_rail or rail) },
                { { pad(text, inner) .. " ", group } }
            )
        )
    end
    local blank = { " ", groups.text }
    -- Padded with the text's background, the status at the right.
    local function add_header(header, status)
        local row = { unpack(rail) }
        -- Cut to leave a space before the statuses, as no row is wider than the thread.
        local room, used = inner - 2, 0
        for _, part in ipairs(header) do
            if used < room then
                local text = M.fit(part[1], room - used)
                table.insert(row, { text, part[2] })
                used = used + vim.fn.strdisplaywidth(text)
            end
        end
        table.insert(row, { string.rep(" ", inner - used - 1), groups.text })
        vim.list_extend(row, { status or blank, blank })
        table.insert(rows, row)
    end
    -- Where each comment's text is, under a row with the thread's icon right after the rail and its status at its
    -- right, cut like a header.
    local texts = {}
    local top_row, used = { rail[1] }, 0
    for _, part in ipairs(top) do
        local text = M.fit(part[1], math.max(inner - used, 0))
        table.insert(top_row, { text, part[2] })
        used = used + vim.fn.strdisplaywidth(text)
    end
    vim.list_extend(top_row, {
        { string.rep(" ", inner + 1 - used), groups.text },
        thread_status,
        blank,
    })
    table.insert(rows, top_row)
    for i, comment in ipairs(comments) do
        if i > 1 then
            add("", groups.text)
        end
        texts[i] = {
            header_row = #rows + 1,
            row = #rows + 2,
            rows = #comment.lines,
            starts = comment.starts,
            col = gutter_width + text_col,
            width = inner,
        }
        add_header(comment.header, statuses[i])
        for row, line in ipairs(comment.lines) do
            add(line, comment.group, row == 1 and editing.index == i)
        end
    end
    -- A row between the comments and the reply, when there are comments.
    if #comments > 0 then
        add("", groups.text)
    end
    local reply_header_row = #rows + 1
    add_header(reply.header, statuses.reply)
    for row, line in ipairs(reply.lines) do
        add(line, reply.group, row == 1 and layout.replying)
    end
    -- And one at the bottom.
    add("", groups.text)
    local right = math.max(room - inner, 0)
    return vim.tbl_map(function(row)
        vim.list_extend(row, { rail[1], { string.rep(" ", right) } })
        return vim.list_extend({ unpack(layout.gutter) }, row)
    end, rows),
        {
            row = reply_header_row + 1,
            header_row = reply_header_row,
            starts = reply.starts,
            col = gutter_width + text_col,
            width = inner,
        },
        texts
end

-- Writes the rows of chunks into the buffer as its lines, highlighted in the namespace. Returns where each row's
-- rail ends, found by its highlight, as the gutter's sign can look the same.
function M.write(bufnr, namespace, rows)
    local lines, highlights, rail_ends = {}, {}, {}
    for row, chunks in ipairs(rows) do
        local text = ""
        for _, chunk in ipairs(chunks) do
            local group = type(chunk[2]) == "table" and chunk[2][2]
            if not rail_ends[row] and type(group) == "string" and group:match("Rail$") then
                rail_ends[row] = #text + #chunk[1]
            end
            if chunk[2] then
                table.insert(highlights, { row - 1, #text, #text + #chunk[1], chunk[2] })
            end
            text = text .. chunk[1]
        end
        lines[row] = text
    end
    local modifiable = vim.bo[bufnr].modifiable
    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].modifiable = modifiable
    vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    for _, highlight in ipairs(highlights) do
        local row, first, last, group = unpack(highlight)
        vim.api.nvim_buf_set_extmark(
            bufnr,
            namespace,
            row,
            first,
            { end_col = last, hl_group = group }
        )
    end
    return rail_ends
end

-- Float

local namespace = vim.api.nvim_create_namespace("review_thread_float")

-- The thread's comments as lines, and the rows of their authors.
local function thread_lines(thread)
    local lines, author_rows = {}, {}
    for i, comment in ipairs(thread.comments) do
        if i > 1 then
            table.insert(lines, "")
        end
        table.insert(author_rows, #lines)
        table.insert(lines, comment.author)
        vim.list_extend(lines, vim.split(comment.body, "\n"))
    end
    return lines, author_rows
end

-- Shows the thread under the cursor, closed with q.
function M.show(thread)
    local bufnr = vim.api.nvim_create_buf(false, true)
    local lines, author_rows = thread_lines(thread)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    for _, row in ipairs(author_rows) do
        vim.api.nvim_buf_set_extmark(
            bufnr,
            namespace,
            row,
            0,
            { end_col = #lines[row + 1], hl_group = "ReviewThreadAuthor" }
        )
    end
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].bufhidden = "wipe"
    vim.bo[bufnr].filetype = "markdown"
    local winid = vim.api.nvim_open_win(bufnr, true, {
        relative = "cursor",
        row = 1,
        col = 0,
        width = math.min(80, vim.o.columns - 4),
        height = math.max(math.min(#lines, vim.o.lines - 6), 1),
        border = "rounded",
        title = thread.resolved and " Resolved thread " or " Thread ",
    })
    vim.keymap.set("n", "q", function()
        vim.api.nvim_win_close(winid, true)
    end, { buffer = bufnr })
    return bufnr, winid
end

return M
