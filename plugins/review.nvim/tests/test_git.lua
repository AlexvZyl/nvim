local h = require("tests.helpers")
local git = require("review.git")

local T = {}

-- Runs the function, giving the git processes it started, by their first argument after the cwd.
local function processes_started(fn)
    local started, system = {}, vim.system
    vim.system = function(cmd, ...)
        table.insert(started, cmd[4])
        local process = system(cmd, ...)
        started.last = process
        return process
    end
    local ok, err = pcall(fn)
    vim.system = system
    assert(ok, err)
    return started
end

function T.reads_reuse_one_git_process()
    h.repo(h.lines(5), h.lines(6))
    git.close_reader()
    local started = processes_started(function()
        for _ = 1, 3 do
            assert(git.show("file.txt", "HEAD") == table.concat(h.lines(6), "\n") .. "\n")
        end
    end)
    git.close_reader()
    assert(#started == 1, vim.inspect(started))
end

function T.reads_start_git_again_once_it_exited()
    h.repo(h.lines(5), h.lines(6))
    git.close_reader()
    local started = processes_started(function()
        git.show("file.txt", "HEAD")
    end)
    started.last:kill("sigkill")
    started.last:wait()
    local content = git.show("file.txt", "HEAD")
    git.close_reader()
    assert(content == table.concat(h.lines(6), "\n") .. "\n", content)
end

function T.reads_follow_HEAD_when_it_moves()
    h.repo(h.lines(5), h.lines(6))
    git.close_reader()
    git.show("file.txt", "HEAD")
    h.commit({ ["file.txt"] = h.lines(7) })
    local content = git.show("file.txt", "HEAD")
    git.close_reader()
    assert(content == table.concat(h.lines(7), "\n") .. "\n", content)
end

-- A read waits with vim.wait, which runs callbacks like a refresh that reads too, each getting its own answers.
function T.reads_started_while_another_waits_get_their_own_answers()
    h.repo(h.lines(5), h.lines(6))
    git.close_reader()
    local nested
    vim.schedule(function()
        nested = git.show("file.txt", "dev")
    end)
    local outer = git.show_each({ "file.txt", "file.txt" }, { "HEAD" })
    git.close_reader()
    local base = table.concat(h.lines(5), "\n") .. "\n"
    local head = table.concat(h.lines(6), "\n") .. "\n"
    assert(nested == base, nested)
    assert(outer[1][1] == head and outer[2][1] == head, vim.inspect(outer))
end

-- Larger than a pipe passes at once, with a missing object in between.
function T.reads_large_and_missing_objects_together()
    local lines = h.lines(100000)
    h.repo(lines, lines)
    git.close_reader()
    local contents = git.show_each({ "file.txt", "missing.txt", "file.txt" }, { "HEAD" })
    git.close_reader()
    local expected = table.concat(lines, "\n") .. "\n"
    assert(contents[1][1] == expected and contents[2][1] == nil and contents[3][1] == expected)
end

-- Git lists an untracked repo inside as its directory, which is not a file to review.
function T.untracked_repos_inside_are_skipped()
    h.repo(h.lines(5), h.lines(6))
    vim.fn.mkdir("sub")
    vim.system({ "git", "-C", "sub", "init", "-q" }):wait()
    h.write("sub/file.txt", { "a" })
    h.write("untracked.txt", { "a" })
    local ok, files = pcall(git.changed_files("dev"))
    local paths = ok and vim.tbl_map(function(file)
        return file.path
    end, files) or files
    assert(ok and vim.deep_equal(paths, { "file.txt", "untracked.txt" }), vim.inspect(paths))
end

-- By the branch's name too, like feat for origin/feature, as remote branches are listed with their remote.
function T.review_completes_remote_branches_by_their_name()
    h.repo(h.lines(5), h.lines(6))
    h.git("update-ref", "refs/remotes/origin/feature", "HEAD")
    local by_name = vim.fn.getcompletion("Review feat", "cmdline")
    local by_remote = vim.fn.getcompletion("Review origin/f", "cmdline")
    assert(vim.deep_equal(by_name, { "origin/feature" }), vim.inspect(by_name))
    assert(vim.deep_equal(by_remote, { "origin/feature" }), vim.inspect(by_remote))
end

return T
