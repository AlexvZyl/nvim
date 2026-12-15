-- A thread's comments, on a rail of virtual lines under its line or in a float.
local Button = require("shared.button")
local config = require("review.config")
local syntax = require("review.ui.syntax")

local M = {}

local markdown_cache, markdown_cached = {}, 0

-- Markdown highlights by line and byte, cached as threads redraw often.
local function highlight_markdown(text)
    local cached = markdown_cache[text]
    if cached then
        return cached
    end
    if markdown_cached >= 256 then
        markdown_cache, markdown_cached = {}, 0
    end
    cached = syntax.highlight_lines(text, "markdown")
    markdown_cache[text] = cached
    markdown_cached = markdown_cached + 1
    return cached
end

-- Rail

-- Whether the group links to Normal, or its treesitter fallback does, which the window's 'winhighlight' puts on
-- the thread's background, so the virtual lines leave it out to match.
local function links_to_normal(group)
    while group ~= "Normal" do
        local hl = vim.api.nvim_get_hl(0, { name = group, link = true, create = false })
        if hl.link then
            group = hl.link
        elseif next(hl) == nil and group:find(".", 1, true) then
            group = group:gsub("%.[^.]*$", "")
        else
            return false
        end
    end
    return true
end

-- The most of the text's characters that fit the width, at least one. By cells, as wide characters take two.
local function fit(text, width)
    local head = vim.fn.strcharpart(text, 0, width)
    while vim.api.nvim_strwidth(head) > width and vim.fn.strchars(head) > 1 do
        head = vim.fn.strcharpart(head, 0, vim.fn.strchars(head) - 1)
    end
    return head
end

-- Runs of bytes sharing the same highlight key in paragraph[first..last], nil when none are highlighted.
local function row_spans(paragraph, first, last, line_hls)
    if not line_hls or not next(line_hls) or first > last then
        return nil
    end
    local spans, run_start, run_key = {}, first, line_hls[first]
    for byte = first + 1, last do
        local key = line_hls[byte]
        if key ~= run_key then
            table.insert(spans, { paragraph:sub(run_start, byte - 1), run_key })
            run_start, run_key = byte, key
        end
    end
    table.insert(spans, { paragraph:sub(run_start, last), run_key })
    if #spans == 1 and spans[1][2] == nil then
        return nil
    end
    return spans
end

-- The byte ranges of the paragraph's rows of at most the width, where 'linebreak' breaks them, so the window
-- editing it wraps it the same: after a 'breakat' character when the word after it, with the 'breakat' characters
-- ending that word, would not fit the row. Not in leading 'breakat' characters, like indents.
local function break_rows(paragraph, width)
    local breakat = vim.o.breakat
    local chars = {}
    for start, char in paragraph:gmatch("()([%z\1-\127\194-\244][\128-\191]*)") do
        local breaks = #char == 1 and breakat:find(char, 1, true) ~= nil
        local cells = #char == 1 and 1 or vim.api.nvim_strwidth(char)
        local last = start + #char - 1
        table.insert(chars, { first = start, last = last, cells = cells, breaks = breaks })
    end
    local indent = 1
    while chars[indent] and chars[indent].breaks do
        indent = indent + 1
    end
    local ranges, row_first, row_end, vcol = {}, 1, width, 0
    for i, char in ipairs(chars) do
        -- Too wide for what is left of the row, like a wide character at its end.
        if vcol + char.cells > row_end and vcol > row_end - width then
            table.insert(ranges, { row_first, char.first - 1 })
            row_first, vcol, row_end = char.first, row_end, row_end + width
        end
        local size, after = char.cells, chars[i + 1]
        if i >= indent and char.breaks and after and not after.breaks then
            local vcol2, j = vcol, i + 1
            while chars[j] and (chars[j].breaks or j == i + 1 or not chars[j - 1].breaks) do
                vcol2 = vcol2 + chars[j].cells
                if vcol2 >= row_end - (char.cells - 1) then
                    size = row_end - vcol
                    break
                end
                j = j + 1
            end
        end
        vcol = vcol + size
        if vcol >= row_end then
            table.insert(ranges, { row_first, char.last })
            row_first, row_end = char.last + 1, row_end + width
        end
    end
    if row_first <= #paragraph or #ranges == 0 then
        table.insert(ranges, { row_first, #paragraph })
    end
    return ranges
end

-- The text split into rows of at most the width, like the window editing it wraps them.
local function wrap(text, width, markdown)
    local expanded = text:gsub("\t", "    ")
    local highlights = markdown and highlight_markdown(expanded) or nil
    local rows = {}
    for line, paragraph in ipairs(vim.split(expanded, "\n", { plain = true })) do
        local line_hls = highlights and highlights[line]
        local ranges = vim.api.nvim_strwidth(paragraph) <= width and { { 1, #paragraph } }
            or break_rows(paragraph, width)
        for _, range in ipairs(ranges) do
            table.insert(rows, {
                text = paragraph:sub(range[1], range[2]),
                spans = row_spans(paragraph, range[1], range[2], line_hls),
            })
        end
    end
    return rows
end

-- The rows of the text under its section's window, which wraps it itself, as many as the window shows.
local function fit_rows(rows, count)
    if not count then
        return rows
    end
    rows = vim.list_slice(rows, 1, count)
    for _ = #rows + 1, count do
        table.insert(rows, { text = "" })
    end
    return rows
end

-- An icon of one cell, a space when empty.
function M.cell(icon)
    return icon ~= "" and icon or " "
end

-- Cells between a text and the rail on its right, like the two on its left.
local right_padding = 2

local function pad(text, width)
    return text .. string.rep(" ", width - vim.api.nvim_strwidth(text))
end

-- When the comment was written: its time today, else how many days ago.
local function when(time, format)
    local function day(at)
        local date = os.date("*t", at)
        return os.time({ year = date.year, month = date.month, day = date.day, hour = 12 })
    end
    local days = math.floor((day(os.time()) - day(time)) / 86400 + 0.5)
    if days < 1 then
        return os.date(format, time)
    end
    return days .. (days == 1 and " day ago" or " days ago")
end

-- The thread as virtual lines from the window's first cell: a rail of its comments under their authors, then the
-- reply under ours.
-- Also returns where the reply's and each comment's texts are.
function M.buttons(thread, show_reply)
    if show_reply or #thread.comments == 0 then
        return {}
    end
    local buttons = { { id = "reply", text = "Reply" } }
    if not (thread.new or thread.draft) then
        table.insert(
            buttons,
            { id = "resolve", text = thread.resolved and "Unresolve" or "Resolve" }
        )
    end
    return buttons
end

function M.rail(thread, layout)
    local options = config.options.forge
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
    -- Over the text's background, which Comment it links to has none of.
    local placeholder_group = { groups.text, "ReviewThreadPlaceholder" }
    -- The rail's cell, then two spaces, on the threads' background.
    local edge = layout.bare and "" or options.rail.left
    local right_edge = { layout.bare and "" or options.rail.right, groups.rail_fg }
    local rail = {
        { edge, { groups.rail, groups.rail_fg } },
        { "  ", groups.rail },
    }
    -- On the first row of the text being written, the icon in the first of the spaces.
    local selected_rail = {
        rail[1],
        { M.cell(options.selected_icon), { groups.rail, "ReviewThreadEditable" } },
        { " ", groups.rail },
    }
    local thread_status = layout.synced and { M.cell(options.synced_icon), "ReviewThreadSynced" }
        or { M.cell(options.unsynced_icon), "ReviewThreadUnsynced" }
    -- At the right of a comment's header and of the reply's.
    local statuses = layout.statuses or {}
    local text_col = vim.api.nvim_strwidth(rail[1][1] .. rail[2][1])
    local text_width = layout.window_width
    -- The rail and its spaces before the text, as many after it, then the rail.
    local around_text = text_col + right_padding + vim.api.nvim_strwidth(right_edge[1])
    local room = text_width - around_text
    -- The text's columns of a thread's width.
    local function columns(width)
        return (width < 1 and math.floor(text_width * width) or width) - around_text
    end
    -- As wide as the window with full_width, like in a preview.
    local max_inner =
        math.max(math.min(layout.full_width and room or columns(options.max_width), room), 1)
    -- The thread's icon at the top left, by its state, and room for its status after it.
    local pending = vim.iter(thread.comments):any(function(comment)
        return comment.draft
    end)
    local icon, icon_group = options.thread_icon, nil
    if thread.resolved then
        icon, icon_group = options.resolved_icon, "ReviewThreadResolvedIcon"
    elseif pending then
        icon, icon_group = options.pending_icon, "ReviewThreadPendingIcon"
    elseif layout.outdated then
        icon, icon_group = options.outdated_icon, "ReviewThreadOutdatedIcon"
    elseif thread.new then
        icon = options.local_icon
        icon_group = options.comment_mode == "review" and "ReviewThreadPendingIcon"
            or "ReviewThreadLocalIcon"
    end
    local top = { { icon, icon_group and { groups.header, icon_group } or groups.header } }
    local top_width = vim.api.nvim_strwidth(icon)
    -- Each comment as its header, then its lines. The section the cursor is in fits its window's rows.
    local active = layout.active or {}
    local full = layout.full_width or active.full
    local comments, widest =
        {}, math.max(
            full and max_inner or math.min(columns(options.min_width), max_inner),
            -- Right after the rail, two cells before a header's text, with the status.
            top_width
        )
    for i, comment in ipairs(thread.comments) do
        -- The time, then the name bold in the name's colour.
        local header = { { config.author_name(comment.author), groups.header } }
        if options.times and comment.time then
            table.insert(header, 1, {
                when(comment.time, options.time_format) .. " ",
                { groups.text, "ReviewThreadTime" },
            })
        end
        local header_width = 0
        for _, part in ipairs(header) do
            header_width = header_width + vim.api.nvim_strwidth(part[1])
        end
        -- Room for the statuses, kept so the thread keeps its width, a space either side of them, in the text's
        -- padding.
        local room_width = header_width + 3 - right_padding
        local body = (layout.edit_drafts or {})[i] or comment.body
        -- Emptied, it is to be deleted.
        local deleted = vim.trim(body) == ""
        local lines = wrap(deleted and "Deleted" or body, max_inner, not deleted)
        if active.section == i then
            lines = fit_rows(lines, layout.open_rows)
        end
        comments[i] = {
            header = header,
            lines = lines,
            group = deleted and placeholder_group or groups.text,
        }
        widest = math.max(widest, room_width)
        for _, line in ipairs(comments[i].lines) do
            widest = math.max(widest, vim.api.nvim_strwidth(line.text))
        end
    end
    -- The reply, like a comment: under our name, its draft or a placeholder, shown once opened or drafted.
    local show_reply = not layout.bare
        and (
            #comments == 0
            or (layout.draft or "") ~= ""
            or statuses.reply ~= nil
            or active.section == "reply"
        )
    local reply
    if show_reply then
        local empty_draft = (layout.draft or "") == ""
        local reply_lines =
            wrap(empty_draft and "Reply" or layout.draft, max_inner, not empty_draft)
        if active.section == "reply" then
            reply_lines = fit_rows(reply_lines, layout.open_rows)
        end
        reply = {
            header = {
                { layout.author and config.author_name(layout.author) or "you", groups.header },
            },
            lines = reply_lines,
            group = empty_draft and placeholder_group or groups.text,
        }
        widest = math.max(widest, vim.api.nvim_strwidth(reply.header[1][1]) + 3 - right_padding)
        for _, line in ipairs(reply.lines) do
            widest = math.max(widest, vim.api.nvim_strwidth(line.text))
        end
    end
    local buttons = not layout.bare and M.buttons(thread, show_reply) or {}
    local button_row = #buttons > 0
            and Button.row(buttons, {
                selected = active.button,
                edges = options.button_edges,
                group = "ReviewThreadButton",
                selected_group = "ReviewThreadButtonSelected",
                gap_group = groups.text,
            })
        or nil
    if button_row then
        widest = math.max(widest, button_row.width)
    end
    local inner = math.min(widest, max_inner)
    -- With the padding after the text, which headers' statuses go in.
    local outer = inner + right_padding
    local rows = {}
    local function span_group(base, key)
        if not key then
            return base
        end
        local groups = { base }
        for _, group in ipairs(vim.split(key, "\0", { plain = true })) do
            if not links_to_normal(group) then
                table.insert(groups, group)
            end
        end
        return #groups == 1 and base or groups
    end
    local function add(line, group, selected)
        local row = { unpack(selected and selected_rail or rail) }
        local text = type(line) == "table" and line.text or line
        local spans = type(line) == "table" and line.spans
        if not spans then
            table.insert(row, { pad(text, outer), group })
        else
            for _, span in ipairs(spans) do
                table.insert(row, { span[1], span_group(group, span[2]) })
            end
            local padding = string.rep(" ", outer - vim.api.nvim_strwidth(text))
            if spans[#spans][2] == nil then
                row[#row][1] = row[#row][1] .. padding
            else
                table.insert(row, { padding, group })
            end
        end
        table.insert(rows, row)
    end
    local blank, gap = { " ", groups.text }, { " ", groups.text }
    -- Padded with the text's background, the status at the right.
    local function add_header(header, status)
        local row = { unpack(rail) }
        -- Cut to leave a space either side of the status, as no row is wider than the thread.
        local room, used = outer - 3, 0
        for _, part in ipairs(header) do
            if used < room then
                local text = fit(part[1], room - used)
                table.insert(row, { text, part[2] })
                used = used + vim.api.nvim_strwidth(text)
            end
        end
        table.insert(row, { string.rep(" ", outer - used - 2), groups.text })
        table.insert(row, status or blank)
        table.insert(row, gap)
        table.insert(rows, row)
    end
    -- Where each comment's text is, under a row with the thread's icon right after the rail and its status at its
    -- right, cut like a header.
    local texts = {}
    local top_row, used = { rail[1] }, 0
    for _, part in ipairs(top) do
        local text = fit(part[1], math.max(outer - used, 0))
        table.insert(top_row, { text, part[2] })
        used = used + vim.api.nvim_strwidth(text)
    end
    vim.list_extend(top_row, {
        { string.rep(" ", outer - used), groups.text },
        thread_status,
        gap,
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
            col = text_col,
            width = inner,
        }
        add_header(comment.header, statuses[i])
        for row, line in ipairs(comment.lines) do
            add(line, comment.group, row == 1 and active.selected == i)
        end
    end
    local reply_header_row = #rows + 1
    if reply then
        -- A row between the comments and the reply, when there are comments.
        if #comments > 0 then
            add("", groups.text)
            reply_header_row = reply_header_row + 1
        end
        add_header(reply.header, statuses.reply)
        for row, line in ipairs(reply.lines) do
            add(line, reply.group, row == 1 and active.selected == "reply")
        end
    end
    local buttons_rect
    if button_row then
        -- Two blank rows match the reply's blank row + header, keeping thread height steady on toggle.
        add("", groups.text)
        add("", groups.text)
        local row, used = { unpack(active.selected == "reply" and selected_rail or rail) }, 0
        for _, chunk in ipairs(button_row.chunks) do
            if used < outer then
                local text = fit(chunk[1], outer - used)
                table.insert(row, { text, chunk[2] })
                used = used + vim.api.nvim_strwidth(text)
            end
        end
        if used < outer then
            table.insert(row, { string.rep(" ", outer - used), groups.text })
        end
        table.insert(rows, row)
        buttons_rect = { row = #rows, rows = 1, col = text_col, width = inner }
    end
    add("", groups.text)
    local right = math.max(room - inner, 0)
    for _, row in ipairs(rows) do
        vim.list_extend(row, { right_edge, { string.rep(" ", right) } })
    end
    return rows,
        reply and {
            row = reply_header_row + 1,
            header_row = reply_header_row,
            rows = #reply.lines,
            col = text_col,
            width = inner,
        },
        texts,
        buttons_rect
end

-- Writes the rows of chunks into the buffer as its lines, highlighted in the namespace.
function M.write(bufnr, namespace, rows)
    local lines, highlights = {}, {}
    for row, chunks in ipairs(rows) do
        local text = ""
        for _, chunk in ipairs(chunks) do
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
        table.insert(lines, config.author_name(comment.author))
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
