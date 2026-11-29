-- A thread's comments, in a box of virtual lines under its line or in a float.
local M = {}

-- Box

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
                    local head = vim.fn.strcharpart(word, 0, width)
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

-- A border as chunks, like "╭─ label ───╮", for a box with text the inner width.
local function border(left, label, right, inner, groups)
    if label == "" then
        return { { left .. string.rep("─", inner + 2) .. right, groups.border } }
    end
    label = vim.fn.strcharpart(label, 0, inner - 2)
    local fill = inner - 1 - vim.fn.strdisplaywidth(label)
    return { { left .. "─", groups.border }, { " " .. label .. " ", groups.label }, { string.rep("─", fill) .. right, groups.border } }
end

-- The thread as virtual lines, each its chunks: the gutter's chunks, then the box at the indent, with the indent and
-- the rest of the window in the line's highlight. Layout has gutter, indent, line_group, window_width, min_width,
-- max_width, outdated and icon.
function M.box(thread, layout)
    local groups = thread.resolved and { border = "ReviewThreadResolved", label = "ReviewThreadResolved", text = "ReviewThreadResolved" }
        or { border = "ReviewThreadBorder", label = "ReviewThreadBorderAuthor", text = "ReviewThread" }
    local gutter_width = 0
    for _, chunk in ipairs(layout.gutter) do
        gutter_width = gutter_width + vim.fn.strdisplaywidth(chunk[1])
    end
    local text_width = layout.window_width - gutter_width
    local function columns(width)
        return width < 1 and math.floor(text_width * width) or width
    end
    local room = text_width - layout.indent - 4
    local max_inner = math.max(math.min(columns(layout.max_width), room), 1)
    local tags = table.concat(vim.list_extend(layout.outdated and { "outdated" } or {}, thread.resolved and { "resolved" } or {}), " · ")
    local wrapped, widest = {}, math.min(columns(layout.min_width), max_inner)
    for i, comment in ipairs(thread.comments) do
        wrapped[i] = wrap(comment.body, max_inner)
        for _, line in ipairs(wrapped[i]) do
            widest = math.max(widest, vim.fn.strdisplaywidth(line))
        end
    end
    local inner = math.min(widest, max_inner)
    local rows = {}
    for i, comment in ipairs(thread.comments) do
        local author = i == 1 and layout.icon .. " " .. comment.author or comment.author
        table.insert(rows, border(i == 1 and "╭" or "├", author, i == 1 and "╮" or "┤", inner, groups))
        for _, line in ipairs(wrapped[i]) do
            table.insert(rows, { { "│ ", groups.border }, { pad(line, inner), groups.text }, { " │", groups.border } })
        end
    end
    table.insert(rows, border("╰", tags, "╯", inner, groups))
    local right = math.max(room - inner, 0)
    return vim.tbl_map(function(row)
        table.insert(row, 1, { string.rep(" ", layout.indent), layout.line_group })
        table.insert(row, { string.rep(" ", right), layout.line_group })
        return vim.list_extend(vim.deepcopy(layout.gutter), row)
    end, rows)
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
        vim.api.nvim_buf_set_extmark(bufnr, namespace, row, 0, { end_col = #lines[row + 1], hl_group = "ReviewThreadAuthor" })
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
