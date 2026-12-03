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

function T.a_file_deleted_locally_has_the_local_style()
    local main, panel = setup(false)
    open(panel)
    local buf = vim.api.nvim_win_get_buf(main)
    assert(
        vim.deep_equal(vim.api.nvim_buf_get_lines(buf, 0, -1, false), h.lines(5)),
        "not the old contents"
    )
    local mark = h.marks(buf, "review", 1, 2)[1]
    assert(vim.bo[buf].filetype == "text", vim.bo[buf].filetype)
    assert(mark and mark[4].sign_text == h.sign_cells(true), vim.inspect(mark))
    assert(
        mark[4].line_hl_group == "ReviewLocalDelete"
            and mark[4].number_hl_group == "ReviewLocalDeleteNr"
    )
    require("review").stop()
end

function T.deleted_file_buffers_go_when_the_review_stops()
    local main, panel = setup(true)
    open(panel)
    require("review").stop()
    assert(vim.fn.bufnr("review://file.txt") == -1, "buffer left")
    assert(vim.api.nvim_win_is_valid(main), "window closed")
end

function T.deleted_file_buffers_go_when_switching_ref()
    local _, panel = setup(true)
    h.git("tag", "other", "dev")
    open(panel)
    require("review").start("other")
    assert(vim.fn.bufnr("review://file.txt") == -1, "buffer left")
    require("review").stop()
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
