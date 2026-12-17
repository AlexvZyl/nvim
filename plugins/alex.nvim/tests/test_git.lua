local T = {}

local function git(dir, ...)
    local result = vim.system({ "git", "-C", dir, ... }, { text = true }):wait()
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
end

-- A repo with a.txt committed as "Add a", edited in a buffer.
local function repo()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    git(dir, "init", "-q")
    git(dir, "config", "user.email", "test@example.com")
    git(dir, "config", "user.name", "Test")
    vim.fn.writefile({ "one", "two" }, dir .. "/a.txt")
    git(dir, "add", ".")
    git(dir, "commit", "-q", "-m", "Add a")
    vim.cmd.edit(dir .. "/a.txt")
    return dir
end

-- The float's lines, or what was notified instead.
local function show_line_commit(line)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    local notify, notified = vim.notify, nil
    vim.notify = function(message)
        notified = message
    end
    local win = vim.api.nvim_get_current_win()
    require("alex.native.git").show_line_commit()
    vim.notify = notify
    if vim.api.nvim_get_current_win() == win then
        return nil, notified
    end
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_win_close(0, true)
    return lines
end

function T.a_committed_line_shows_its_commit()
    repo()
    local lines = assert(show_line_commit(2))
    assert(vim.tbl_contains(lines, "    Add a"), vim.inspect(lines))
end

function T.unsaved_lines_above_still_show_the_line_s_commit()
    repo()
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { "new 1", "new 2" })
    local lines = assert(show_line_commit(4))
    assert(vim.tbl_contains(lines, "    Add a"), vim.inspect(lines))
    local _, notified = show_line_commit(1)
    assert(notified == "Uncommitted change", notified)
end

function T.an_untracked_file_says_so()
    local dir = repo()
    vim.fn.writefile({ "x" }, dir .. "/b.txt")
    vim.cmd.edit(dir .. "/b.txt")
    local _, notified = show_line_commit(1)
    -- Nor is a new file in a directory not made yet.
    vim.cmd.edit(dir .. "/new/c.txt")
    local _, in_new_directory = show_line_commit(1)
    assert(
        notified == "Not committed" and in_new_directory == "Not committed",
        vim.inspect({ notified, in_new_directory })
    )
end

return T
