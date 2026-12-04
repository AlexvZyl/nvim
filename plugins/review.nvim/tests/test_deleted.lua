local h = require("tests.helpers")

local T = {}

-- file.txt deleted, committed or only locally, and other.txt added, with the review running.
local function setup(committed)
    h.repo(h.lines(5), h.lines(5))
    h.commit({ ["other.txt"] = { "a" } })
    if committed then
        h.git("rm", "-q", "file.txt")
        h.git("commit", "-qm", "delete")
    else
        os.remove("file.txt")
    end
    return h.review()
end

-- Selects the deleted file in the panel.
local function open(panel)
    vim.api.nvim_set_current_win(panel)
    h.pick("file.txt")
end

local function selected(panel_buf)
    for _, mark in
        ipairs(
            h.marks(
                panel_buf,
                "review_panel_selected",
                1,
                vim.api.nvim_buf_line_count(panel_buf) + 1
            )
        )
    do
        if mark[4].line_hl_group == "ReviewPanelLine" then
            return vim.api.nvim_buf_get_lines(panel_buf, mark[2], mark[2] + 1, true)[1]
        end
    end
end

-- Struck through in the panel, opening as its old lines, deleted in full, in the local style when not committed.
function T.deleted_files_are_struck_through_and_open_as_their_old_lines()
    for _, committed in ipairs({ true, false }) do
        local main, panel, panel_buf = setup(committed)
        local row = vim.iter(ipairs(vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)))
            :find(function(_, line)
                return vim.endswith(line, "file.txt")
            end)
        local struck = vim.iter(h.marks(panel_buf, "review_panel", row, row + 1)):any(function(mark)
            return mark[4].hl_group == "ReviewPanelDeleted"
        end)
        open(panel)
        local buf = vim.api.nvim_win_get_buf(main)
        local lines, name =
            vim.api.nvim_buf_get_lines(buf, 0, -1, false), vim.api.nvim_buf_get_name(buf)
        local modifiable, filetype = vim.bo[buf].modifiable, vim.bo[buf].filetype
        local mark = h.marks(buf, "review", 1, 6)[1]
        require("review").stop()
        assert(struck, "not struck through")
        assert(
            vim.deep_equal(lines, h.lines(5)) and not modifiable and filetype == "text",
            vim.inspect({ committed, lines, modifiable, filetype })
        )
        assert(not committed or name == "review://file.txt", name)
        assert(mark and mark[4].end_row == 4, vim.inspect(mark))
        assert(
            mark[4].sign_text == h.sign_cells(not committed)
                and mark[4].line_hl_group == (committed and "ReviewDelete" or "ReviewLocalDelete")
                and mark[4].number_hl_group
                    == (committed and "ReviewDeleteNr" or "ReviewLocalDeleteNr"),
            vim.inspect({ committed, mark })
        )
    end
end

-- Or the ref is switched.
function T.deleted_file_buffers_go_when_the_review_stops()
    local main, panel = setup(true)
    open(panel)
    require("review").stop()
    local stopped, kept = vim.fn.bufnr("review://file.txt"), vim.api.nvim_win_is_valid(main)
    _, panel = setup(true)
    h.git("tag", "other", "dev")
    open(panel)
    require("review").start("other")
    local switched = vim.fn.bufnr("review://file.txt")
    require("review").stop()
    assert(stopped == -1 and switched == -1, vim.inspect({ stopped, switched }))
    assert(kept, "window closed")
end

function T.the_panel_follows_to_a_deleted_file()
    local main, panel, panel_buf = setup(true)
    open(panel)
    local deleted = vim.api.nvim_win_get_buf(main)
    vim.api.nvim_set_current_win(main)
    vim.cmd.edit("other.txt")
    assert(selected(panel_buf):match("other.txt$"), selected(panel_buf))
    vim.cmd.buffer(deleted)
    assert(selected(panel_buf):match("file.txt$"), selected(panel_buf))
    require("review").stop()
end

-- Named by repo path, so changing the cwd keeps them.
function T.deleted_files_stay_open_when_the_cwd_changes()
    local root = h.repo(h.lines(5), h.lines(5))
    h.commit({ ["sub/gone.txt"] = { "a", "b" } })
    require("review").stop()
    h.git("checkout", "-q", "dev")
    h.git("merge", "-q", "branch")
    h.git("checkout", "-q", "branch")
    h.git("rm", "-q", "sub/gone.txt")
    h.git("commit", "-qm", "delete")
    local main, panel = h.review()
    vim.api.nvim_set_current_win(panel)
    h.pick("gone.txt")
    local buf = vim.api.nvim_win_get_buf(main)
    vim.fn.mkdir("sub")
    vim.cmd.cd("sub")
    local shown = vim.api.nvim_win_get_buf(main)
    local lines = vim.api.nvim_buf_get_lines(shown, 0, -1, false)
    require("review").stop()
    vim.cmd.cd(root)
    assert(shown == buf and vim.deep_equal(lines, { "a", "b" }), vim.inspect(lines))
end

-- Without going through the panel, the file is empty with what was in it as deleted lines above.
function T.editing_a_deleted_file_shows_it_as_deleted_lines()
    local main = setup(true)
    vim.api.nvim_set_current_win(main)
    vim.cmd.edit("file.txt")
    h.flush()
    local marks = h.marks(vim.api.nvim_get_current_buf(), "review_deleted", 1, 1)
    assert(#marks == 1 and #h.virt_lines(marks[1]) == 5, vim.inspect(marks))
    assert(vim.fn.winsaveview().topfill == 5, "deleted lines above the top not shown")
    require("review").stop()
end

return T
