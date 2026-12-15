local U = require("alex.utils")

local M = {}

local function git(file_dir, ...)
    local result = vim.system({ "git", "-C", file_dir, ... }, { text = true }):wait()
    return result.code == 0 and vim.split(result.stdout, "\n", { trimempty = true }) or nil
end

function M.show_line_commit()
    local file = U.current_buffer_name()
    if file == "" then
        return vim.notify("No file", vim.log.levels.WARN)
    end
    local line = vim.api.nvim_win_get_cursor(0)[1]
    local file_dir = vim.fn.fnamemodify(file, ":h")
    local blame =
        git(file_dir, "blame", "-L", string.format("%d,%d", line, line), "--porcelain", file)
    if not blame or #blame == 0 then
        return vim.notify("Not in a git repository", vim.log.levels.WARN)
    end
    local sha = vim.split(blame[1], " ")[1]
    if not sha or sha:match("^0+$") then
        return vim.notify("Uncommitted change", vim.log.levels.INFO)
    end
    -- Git wraps the message to the float, leaving the diff unwrapped
    local format = "format:commit %%H%%nAuthor: %%an <%%ae>%%nDate:   %%ad%%n%%n%%w(%d,4,4)%%B"
    local show = git(file_dir, "show", "--pretty=" .. format:format(U.float_width()), sha)
    if not show then
        return vim.notify("Failed to show commit " .. sha, vim.log.levels.ERROR)
    end
    U.open_float(show, "git")
end

return M
