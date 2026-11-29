-- A float showing a thread's comments.
local M = {}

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
