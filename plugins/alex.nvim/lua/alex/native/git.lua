local U = require("alex.utils")

local M = {}

-- The output's lines, or nil and git's error.
local function git(file_dir, args, stdin)
    local command = vim.list_extend({ "git", "-C", file_dir }, args)
    local result = vim.system(command, { text = true, stdin = stdin }):wait()
    if result.code ~= 0 then
        return nil, result.stderr
    end
    return vim.split(result.stdout, "\n", { trimempty = true })
end

function M.show_line_commit()
    local file = U.current_buffer_name()
    if file == "" then
        return vim.notify("No file", vim.log.levels.WARN)
    end
    local line = vim.api.nvim_win_get_cursor(0)[1]
    -- The nearest directory that exists, for a file in one not made yet.
    local file_dir = vim.fn.fnamemodify(file, ":h")
    while vim.fn.isdirectory(file_dir) == 0 do
        file_dir = vim.fs.dirname(file_dir)
    end
    -- Blames the buffer, so unsaved edits don't shift the lines.
    local range = string.format("%d,%d", line, line)
    local blame, err = git(
        file_dir,
        { "blame", "-L", range, "--porcelain", "--contents", "-", "--", file },
        vim.api.nvim_buf_get_lines(0, 0, -1, false)
    )
    if not blame then
        local untracked = err:match("no such path")
        return vim.notify(
            untracked and "Not committed" or "Not in a git repository",
            vim.log.levels.WARN
        )
    end
    local sha = vim.split(blame[1], " ")[1]
    if sha:match("^0+$") then
        return vim.notify("Uncommitted change", vim.log.levels.INFO)
    end
    -- Git wraps the message to the float, leaving the diff unwrapped
    local format = "format:commit %%H%%nAuthor: %%an <%%ae>%%nDate:   %%ad%%n%%n%%w(%d,4,4)%%B"
    local show = git(file_dir, { "show", "--pretty=" .. format:format(U.float_width()), sha })
    if not show then
        return vim.notify("Failed to show commit " .. sha, vim.log.levels.ERROR)
    end
    U.open_float(show, "git")
end

return M
