local h = require("tests.helpers")

local T = {}

-- Until the watcher has reloaded after git moved HEAD.
local function wait(condition, message)
    assert(vim.wait(3000, condition, 20), message)
end

local function panel_lines()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.bo[buf].filetype == "review" then
            return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
        end
    end
    return ""
end

local function sign(buf, line)
    local mark = h.marks(buf, "review", line, line)[1]
    return mark and mark[4].sign_text
end

function T.switching_branch_reloads_the_files()
    h.repo(h.lines(5), h.lines(6))
    h.git("checkout", "-qb", "other", "dev")
    h.commit({ ["other.txt"] = { "a" } })
    h.git("checkout", "-q", "branch")
    h.review()
    assert(panel_lines():match("file.txt") and not panel_lines():match("other.txt"), panel_lines())
    local notified
    local notify = vim.notify
    vim.notify = function(message)
        notified = message
    end
    h.git("checkout", "-q", "other")
    wait(function()
        return panel_lines():match("other.txt") ~= nil
    end, "panel not reloaded")
    vim.notify = notify
    assert(not panel_lines():match("file.txt"), panel_lines())
    assert(notified == "Reviewing other against dev", tostring(notified))
    require("review").stop()
end

-- What was reviewed is kept by branch, so a new branch at the same commit starts unreviewed.
function T.switching_branch_loads_its_own_review()
    h.repo(h.lines(5), h.lines(6))
    h.review()
    vim.fn.cursor(vim.fn.search("file.txt$"), 1)
    h.mark_reviewed()
    assert(not panel_lines():match("file.txt"), panel_lines())
    local notify = vim.notify
    vim.notify = function(...) end
    h.git("checkout", "-qb", "other")
    wait(function()
        return panel_lines():match("file.txt") ~= nil
    end, "reviewed on the other branch")
    vim.notify = notify
    require("review").stop()
end

-- dev moved on after the branch, and the other branch starts from there.
function T.switching_to_a_new_merge_base_rerenders()
    local committed = h.edit(h.lines(10), { [3] = "branch 3" })
    h.repo(h.lines(10), committed)
    h.git("checkout", "-q", "dev")
    h.commit({ ["file.txt"] = committed })
    h.git("checkout", "-qb", "other")
    h.git("checkout", "-q", "branch")
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    assert(sign(buf, 3), "line 3 not changed")
    h.git("checkout", "-q", "other")
    vim.cmd("checktime")
    wait(function()
        return sign(buf, 3) == nil
    end, "line 3 still changed")
    require("review").stop()
end

-- Same merge base, but what is committed moved.
function T.committing_restyles_local_changes()
    h.repo(h.lines(10), h.lines(10), h.edit(h.lines(10), { [3] = "local 3" }))
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    assert(sign(buf, 3) == h.sign_cells(true), vim.inspect(sign(buf, 3)))
    h.git("commit", "-qam", "commit")
    wait(function()
        return sign(buf, 3) == h.sign_cells(false)
    end, "still local: " .. vim.inspect(sign(buf, 3)))
    require("review").stop()
end

-- A shell command can change the files without moving HEAD.
function T.a_shell_command_reloads_the_files()
    h.repo(h.lines(5), h.lines(5))
    h.write("local.txt", { "a" })
    h.review()
    assert(panel_lines():match("local.txt"), panel_lines())
    vim.cmd("silent !rm local.txt")
    wait(function()
        return not panel_lines():match("local.txt")
    end, "not reloaded: " .. panel_lines())
    require("review").stop()
end

function T.a_deleted_file_restored_by_switching_branch_goes()
    h.repo(h.lines(5), h.lines(5))
    h.git("checkout", "-qb", "other", "dev")
    h.commit({ ["other.txt"] = { "a" } })
    h.git("checkout", "-q", "branch")
    h.git("rm", "-q", "file.txt")
    h.git("commit", "-qm", "delete")
    local main = h.review()
    vim.api.nvim_win_set_buf(main, require("review.ui.deleted").open("file.txt"))
    h.git("checkout", "-q", "other")
    wait(function()
        return vim.fn.bufnr("review://file.txt") == -1
    end, "deleted file buffer left")
    local name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main))
    assert(vim.fn.fnamemodify(name, ":t") == "file.txt", name)
    require("review").stop()
end

function T.committing_a_deletion_restyles_its_buffer()
    h.repo(h.lines(5), h.lines(5))
    os.remove("file.txt")
    local main = h.review()
    local buf = require("review.ui.deleted").open("file.txt")
    vim.api.nvim_win_set_buf(main, buf)
    assert(sign(buf, 1) == h.sign_cells(true), vim.inspect(sign(buf, 1)))
    h.git("commit", "-qam", "delete")
    wait(function()
        return sign(buf, 1) == h.sign_cells(false)
    end, "still local: " .. vim.inspect(sign(buf, 1)))
    require("review").stop()
end

-- Reviewed at the blob in HEAD, so only a commit changing it again brings it back.
function T.a_reviewed_file_comes_back_changed_once_committed_again()
    h.repo(h.lines(5), h.lines(6))
    local _, _, panel_buf = h.review()
    vim.fn.cursor(vim.fn.search("file.txt$"), 1)
    h.mark_reviewed()
    assert(not panel_lines():match("file.txt"), panel_lines())
    h.commit({ ["file.txt"] = h.lines(7) })
    wait(function()
        return panel_lines():match("file.txt") ~= nil
    end, "reviewed file not back")
    local mark = h.marks(panel_buf, "review_panel", 1, 1)[1]
    require("review").stop()
    assert(
        mark and mark[4].virt_text and mark[4].virt_text[1][2] == "ReviewChanged",
        vim.inspect(mark)
    )
end

-- Reviewed as on disk, so saving an edit brings it back, unless tracking git, where only a commit does.
function T.saving_an_edit_brings_a_reviewed_file_back_when_tracking_content()
    local config = require("review.config").options
    local back = {}
    for _, tracking in ipairs({ "content", "git" }) do
        config.tracking = tracking
        h.repo(h.lines(5), h.lines(6))
        local main = h.review()
        vim.fn.cursor(vim.fn.search("file.txt$"), 1)
        h.mark_reviewed()
        vim.api.nvim_set_current_win(main)
        vim.cmd.edit("file.txt")
        vim.api.nvim_buf_set_lines(0, 0, 1, false, { "edited" })
        vim.cmd("silent write")
        back[tracking] = vim.wait(1000, function()
            return panel_lines():match("file.txt") ~= nil
        end, 20)
        require("review").stop()
    end
    config.tracking = "content"
    assert(back.content and not back.git, vim.inspect(back))
end

-- An untracked file too, which is in neither HEAD nor the base.
function T.saving_an_edit_brings_a_reviewed_untracked_file_back()
    h.repo(h.lines(5), h.lines(5))
    h.write("new.txt", { "a" })
    local main = h.review()
    vim.fn.cursor(vim.fn.search("new.txt$"), 1)
    h.mark_reviewed()
    local reviewed = panel_lines()
    vim.api.nvim_set_current_win(main)
    vim.cmd.edit("new.txt")
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { "edited" })
    vim.cmd("silent write")
    local back = vim.wait(1000, function()
        return panel_lines():match("new.txt") ~= nil
    end, 20)
    require("review").stop()
    assert(not reviewed:match("new.txt") and back, reviewed)
end

-- Both modes keep git blob hashes, so progress carries over either way while the file is committed as reviewed.
function T.switching_tracking_keeps_what_was_reviewed()
    local config = require("review.config").options
    h.repo(h.lines(5), h.lines(6))
    h.commit({ ["other.txt"] = { "a" } })
    config.tracking = "git"
    h.review()
    vim.fn.cursor(vim.fn.search("file.txt$"), 1)
    h.mark_reviewed()
    config.tracking = "content"
    vim.fn.cursor(vim.fn.search("other.txt$"), 1)
    h.mark_reviewed()
    local listed = {}
    for _, tracking in ipairs({ "git", "content" }) do
        config.tracking = tracking
        require("review").refresh():wait()
        listed[tracking] = panel_lines()
    end
    require("review").stop()
    assert(listed.git == "" and listed.content == "", vim.inspect(listed))
end

-- A file that comes in once the review was saved is marked new until opened.
function T.a_file_added_later_is_new_until_opened()
    h.repo(h.lines(5), h.lines(6))
    local main, panel, panel_buf = h.review()
    local function dot()
        local row = vim.fn.search("added.txt$") - 1
        local mark = h.marks(panel_buf, "review_panel", row + 1, row + 1)[1]
        return mark and mark[4].virt_text and mark[4].virt_text[1][2]
    end
    -- Saves the state with the file seen.
    h.press("ddu")
    h.commit({ ["added.txt"] = { "a" } })
    wait(function()
        return panel_lines():match("added.txt") ~= nil
    end, "added file not listed")
    local marked = dot()
    vim.api.nvim_set_current_win(panel)
    h.pick("added.txt")
    local opened = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main))
    local cleared = dot()
    require("review").stop()
    assert(
        marked == "ReviewNew" and not cleared and opened:match("added.txt$"),
        vim.inspect({ marked, cleared, opened })
    )
end

function T.refreshing_does_not_block_while_git_runs()
    h.repo(h.lines(5), h.lines(6))
    h.review()
    local task = require("review").refresh()
    local pending = not task:completed()
    task:wait(3000)
    require("review").stop()
    assert(pending, "refresh finished before returning")
end

function T.a_new_refresh_closes_the_one_waiting()
    h.repo(h.lines(5), h.lines(6))
    h.review()
    local first = require("review").refresh()
    local second = require("review").refresh()
    local first_ok, first_err = first:pwait(3000)
    local second_ok = second:pwait(3000)
    require("review").stop()
    assert(
        not first_ok and first_err == "closed" and second_ok,
        vim.inspect({ first_ok, first_err, second_ok })
    )
end

function T.stopping_closes_the_refresh()
    h.repo(h.lines(5), h.lines(6))
    h.review()
    local task = require("review").refresh()
    require("review").stop()
    local ok, err = task:pwait(3000)
    assert(not ok and err == "closed", vim.inspect({ ok, err }))
end

return T
