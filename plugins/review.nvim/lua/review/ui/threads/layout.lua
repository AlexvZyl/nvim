-- A thread's comments, on a rail of virtual lines under its line or in a float.
local M = {}

-- Rail

-- The most of the text's characters that fit the width, at least one. By cells, as wide characters take two.
local function fit(text, width)
    local head = vim.fn.strcharpart(text, 0, width)
    while vim.fn.strdisplaywidth(head) > width and vim.fn.strchars(head) > 1 do
        head = vim.fn.strcharpart(head, 0, vim.fn.strchars(head) - 1)
    end
    return head
end

-- The text split into lines of at most the width, at words. Lines that fit stay as they are, keeping code aligned.
local function wrap(text, width)
    local lines = {}
    for _, paragraph in ipairs(vim.split(text:gsub("\t", "    "), "\n")) do
        if vim.fn.strdisplaywidth(paragraph) <= width then
            table.insert(lines, paragraph)
        else
            local line = ""
            for word in paragraph:gmatch("%S+") do
                while vim.fn.strdisplaywidth(word) > width do
                    if line ~= "" then
                        table.insert(lines, line)
                        line = ""
                    end
                    local head = fit(word, width)
                    table.insert(lines, head)
                    word = vim.fn.strcharpart(word, vim.fn.strchars(head))
                end
                local joined = line == "" and word or line .. " " .. word
                if vim.fn.strdisplaywidth(joined) > width then
                    table.insert(lines, line)
                    line = word
                else
                    line = joined
                end
            end
            table.insert(lines, line)
        end
    end
    return lines
end

local function pad(text, width)
    return text .. string.rep(" ", width - vim.fn.strdisplaywidth(text))
end

-- The thread as virtual lines: the gutter, a rail of its comments under their authors, then the reply prompt.
-- Also returns where the prompt's and each comment's texts are.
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
    local placeholder_group = "ReviewThreadResolved"
    -- The rail's cell has the line's background, as the rail is at its edge, then two spaces in the threads'.
    local rail = {
        {
            options.rail,
            { layout.line_group and layout.line_group .. "Nr" or "Normal", groups.rail_fg },
        },
        { "  ", groups.rail },
    }
    local written_rail = {
        rail[1],
        { options.editable_mark, { groups.rail, "ReviewThreadEditable" } },
        { " ", groups.rail },
    }
    local thread_status = layout.synced and { options.synced_icon, "ReviewThreadSynced" }
        or { options.unsynced_icon, "ReviewThreadUnsynced" }
    local statuses = layout.statuses or {}
    -- At the right of headers and the prompt: a comment's status, and on the first row then a space and the thread's.
    local function status_cells(i)
        return i == 1 and 3 or 1
    end
    local text_col = vim.fn.strdisplaywidth(options.rail .. "  ")
    local gutter_width = 0
    for _, chunk in ipairs(layout.gutter) do
        gutter_width = gutter_width + vim.fn.strdisplaywidth(chunk[1])
    end
    local text_width = layout.window_width - gutter_width
    local function columns(width)
        return width < 1 and math.floor(text_width * width) or width
    end
    -- The rail and its spaces before the text, and a space after it.
    local room = text_width - text_col - 1
    -- As wide as the window with full_width, like in a preview.
    local max_inner =
        math.max(math.min(layout.full_width and room or columns(options.max_width), room), 1)
    local tags = vim.list_extend(
        layout.outdated and { "outdated" } or {},
        thread.resolved and { "resolved" } or {}
    )
    -- Each comment as its header, then its lines.
    local editing = layout.editing or {}
    local full = layout.full_width or layout.replying or layout.editing ~= nil
    local comments, widest =
        {}, math.min(columns(full and max_inner or options.min_width), max_inner)
    for i, comment in ipairs(thread.comments) do
        -- The icon and name bold in the name's colour, then the labels.
        local header = { { comment.author, groups.header } }
        if i == 1 then
            table.insert(header, 1, {
                (layout.outdated and options.outdated_icon or options.thread_icon) .. " ",
                groups.header,
            })
            if #tags > 0 then
                table.insert(header, { " · " .. table.concat(tags, " · "), groups.text })
            end
        end
        local header_width = 0
        for _, part in ipairs(header) do
            header_width = header_width + vim.fn.strdisplaywidth(part[1])
        end
        -- Room for the statuses, kept so the thread keeps its width, a space after the header.
        local room_width = header_width + 1 + status_cells(i)
        local draft = editing.index ~= i and (layout.edit_drafts or {})[i]
        local body = editing.index == i and editing.body or draft or comment.body
        comments[i] = {
            header = header,
            lines = wrap(body, max_inner),
            group = groups.text,
        }
        widest = math.max(widest, room_width)
        for _, line in ipairs(comments[i].lines) do
            widest = math.max(widest, vim.fn.strdisplaywidth(line))
        end
    end
    -- The prompt's text is after the prompt and a space, and before a space and the statuses.
    local prompt_room = 2 + 1 + status_cells()
    local draft_lines = wrap(layout.draft or "", math.max(max_inner - prompt_room, 1))
    for _, line in ipairs(draft_lines) do
        widest = math.max(widest, vim.fn.strdisplaywidth(line) + prompt_room)
    end
    local inner = math.min(widest, max_inner)
    local rows = {}
    local function editing_rows(i)
        return editing.index == i
    end
    local function add(text, group, written)
        table.insert(
            rows,
            vim.list_extend(
                { unpack(written and written_rail or rail) },
                { { pad(text, inner) .. " ", group } }
            )
        )
    end
    local blank = { " ", groups.text }
    -- Padded with the text's background, the comment's status at the right, and the first's the thread's after it.
    local function add_header(comment, i)
        local row = { unpack(editing_rows(i) and written_rail or rail) }
        -- Cut to leave a space before the statuses, as no row is wider than the thread.
        local room, used = inner - 1 - status_cells(i), 0
        for _, part in ipairs(comment.header) do
            if used < room then
                local text = fit(part[1], room - used)
                table.insert(row, { text, part[2] })
                used = used + vim.fn.strdisplaywidth(text)
            end
        end
        table.insert(row, { string.rep(" ", inner - used - status_cells(i)), groups.text })
        vim.list_extend(
            row,
            i == 1 and { statuses[i] or blank, blank, thread_status } or { statuses[i] or blank }
        )
        table.insert(row, blank)
        table.insert(rows, row)
    end
    -- Where each comment's text is.
    local texts = {}
    for i, comment in ipairs(comments) do
        if i > 1 then
            add("", groups.text)
        end
        texts[i] = {
            header_row = #rows + 1,
            row = #rows + 2,
            rows = #comment.lines,
            col = gutter_width + text_col,
            width = inner,
        }
        add_header(comment, i)
        for _, line in ipairs(comment.lines) do
            add(line, comment.group, editing_rows(i))
        end
    end
    add("", groups.text)
    local prompt_row = #rows + 1
    for i, line in ipairs(draft_lines) do
        local row = vim.list_extend(
            { unpack(layout.replying and written_rail or rail) },
            { { i == 1 and options.reply_prompt .. " " or "  ", groups.rail } }
        )
        local empty = (layout.draft or "") == ""
        table.insert(row, {
            pad(empty and "Reply" or line, inner - prompt_room) .. " ",
            empty and placeholder_group or groups.text,
        })
        vim.list_extend(row, { i == 1 and statuses.reply or blank, blank })
        table.insert(rows, row)
    end
    local right = math.max(room - inner, 0)
    return vim.tbl_map(function(row)
        table.insert(row, { string.rep(" ", right), layout.line_group })
        return vim.list_extend({ unpack(layout.gutter) }, row)
    end, rows),
        {
            row = prompt_row,
            -- The blank row above it is part of it, like a comment's header.
            header_row = prompt_row - 1,
            -- After the rail, the prompt and their spaces.
            col = gutter_width + text_col + vim.fn.strdisplaywidth(options.reply_prompt .. " "),
            width = inner - prompt_room,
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
