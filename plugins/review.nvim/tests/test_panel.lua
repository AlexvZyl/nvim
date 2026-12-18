local h = require("tests.helpers")

local T = {}

-- The panel open and focused over the file, with 80 changed files so it scrolls.
local function setup()
    h.repo(h.lines(5), h.lines(6))
    local files = {}
    for i = 1, 80 do
        files["f" .. i .. ".txt"] = { "a" }
    end
    h.commit(files)
    h.write("other.txt", { "a", "b", "c", "d", "e" })
    vim.o.lines = 40
    vim.o.columns = 200
    vim.cmd("silent! %bwipeout!")
    vim.cmd.edit("file.txt")
    local main = vim.api.nvim_get_current_win()
    h.start()
    return main, vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
end

local function teardown()
    require("review").stop()
end

local function check(main, panel, panel_buf, name, line)
    assert(vim.api.nvim_win_get_buf(panel) == panel_buf, "panel lost its buffer")
    assert(vim.api.nvim_get_current_win() == main, "focus not on the previous window")
    local opened =
        vim.fn.fnamemodify(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main)), ":t")
    assert(opened == name, opened)
    assert(
        vim.api.nvim_win_get_cursor(main)[1] == line,
        vim.inspect(vim.api.nvim_win_get_cursor(main))
    )
end

-- Like a picker too: the file is not loaded yet, and the cursor is set in the current window after.
function T.editing_from_the_panel_opens_in_the_previous_window()
    local main, panel, panel_buf = setup()
    vim.cmd("edit +4 other.txt")
    check(main, panel, panel_buf, "other.txt", 4)
    vim.api.nvim_set_current_win(panel)
    vim.cmd("buffer file.txt")
    check(main, panel, panel_buf, "file.txt", 1)
    vim.api.nvim_set_current_win(panel)
    vim.cmd("edit f2.txt")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    check(main, panel, panel_buf, "f2.txt", 1)
    teardown()
end

function T.stepping_in_the_panel_opens_the_next_and_previous_file()
    local main, panel, panel_buf = setup()
    vim.api.nvim_set_current_win(panel)
    vim.api.nvim_win_set_cursor(panel, { 1, 0 })
    local function opened()
        return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main)), ":t")
    end
    h.press(h.key("next_file"))
    local line = vim.api.nvim_win_get_cursor(panel)[1]
    local next_name = opened()
    h.press(h.key("next_file"))
    local after_two = vim.api.nvim_win_get_cursor(panel)[1]
    h.press(h.key("prev_file"))
    local back = vim.api.nvim_win_get_cursor(panel)[1]
    local back_name = opened()
    local in_panel = vim.api.nvim_get_current_win() == panel
    teardown()
    assert(line == 2 and after_two == 3 and back == 2, line .. after_two .. back)
    assert(next_name ~= "" and back_name == next_name, next_name .. back_name)
    assert(in_panel, "focus left the panel")
end

function T.stepping_works_from_the_file_window_and_the_keys_are_given_back()
    local main, panel = setup()
    local next_key, prev_key = h.key("next_file"), h.key("prev_file")
    require("review").panel()
    vim.keymap.set("n", next_key, "<Nop>")
    require("review").panel()
    vim.api.nvim_set_current_win(main)
    local start = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")
    h.press(next_key)
    local first = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")
    local in_main = vim.api.nvim_get_current_win() == main
    local line = vim.api.nvim_win_get_cursor(vim.fn.win_getid(1))[1]
    h.press(prev_key)
    local back = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t")
    local panel_win = vim.fn.win_getid(1)
    require("review").panel()
    local gone = vim.fn.maparg(prev_key, "n") == ""
    local restored = vim.fn.maparg(next_key, "n") == "<Nop>"
    vim.keymap.del("n", next_key)
    teardown()
    assert(panel_win ~= main and in_main and first ~= "" and line >= 1, first)
    assert(first ~= start and back == start, start .. first .. back)
    assert(gone and restored, "keys not given back")
end

-- Like a plugin putting a buffer in the panel without autocmds, before the panel was ever left.
function T.a_buffer_put_in_the_panel_without_autocmds_opens_in_the_previous_window()
    local main, panel, panel_buf = setup()
    vim.api.nvim_set_current_win(main)
    vim.api.nvim_win_call(panel, function()
        vim.cmd("noautocmd edit other.txt")
    end)
    vim.cmd("doautocmd BufEnter")
    local active = require("review").active()
    check(main, panel, panel_buf, "other.txt", 1)
    teardown()
    assert(active, "the review stopped")
end

function T.opening_from_the_panel_keeps_its_scroll()
    local _, panel = setup()
    vim.cmd("normal! 50Gzt5j")
    vim.cmd("redraw")
    local before = vim.api.nvim_win_call(panel, vim.fn.winsaveview)
    vim.cmd("edit other.txt")
    vim.cmd("redraw")
    local after = vim.api.nvim_win_call(panel, vim.fn.winsaveview)
    assert(
        before.topline == after.topline and before.lnum == after.lnum,
        vim.inspect({ before, after })
    )
    teardown()
end

-- With no saved state nothing is new, and the first group's directory shows above it.
function T.the_width_is_in_columns_or_a_ratio_kept_as_the_editor_resizes()
    local options = require("review.config").options
    local _, panel = setup()
    local columns = vim.api.nvim_win_get_width(panel)
    teardown()
    options.width = 0.25
    local _, ratio = setup()
    local quarter = vim.api.nvim_win_get_width(ratio)
    vim.o.columns = 100
    vim.api.nvim_exec_autocmds("VimResized")
    local resized = vim.api.nvim_win_get_width(ratio)
    options.width = 60
    teardown()
    assert(
        columns == 60 and quarter == 50 and resized == 25,
        vim.inspect({ columns, quarter, resized })
    )
end

function T.opening_takes_the_same_width_from_every_column()
    local main = setup()
    require("review").panel()
    vim.api.nvim_set_current_win(main)
    vim.cmd("rightbelow vsplit")
    vim.cmd("rightbelow vsplit")
    vim.cmd("wincmd =")
    local columns = vim.api.nvim_tabpage_list_wins(0)
    local before = vim.tbl_map(vim.api.nvim_win_get_width, columns)
    require("review").panel()
    local after = vim.tbl_map(vim.api.nvim_win_get_width, columns)
    teardown()
    local lost = {}
    for i = 1, #before do
        lost[i] = before[i] - after[i]
    end
    local spread = math.max(unpack(lost)) - math.min(unpack(lost))
    assert(#columns == 3 and spread <= 1, vim.inspect({ before, after }))
end

function T.the_panel_opens_on_the_file_it_is_opened_from()
    local main = setup()
    local started = vim.api.nvim_get_current_line()
    vim.api.nvim_set_current_win(main)
    vim.cmd.edit("f50.txt")
    require("review").panel()
    require("review").panel()
    local reopened = vim.api.nvim_get_current_line()
    vim.cmd.enew()
    require("review").panel()
    require("review").panel()
    local unchanged = vim.api.nvim_get_current_line()
    teardown()
    assert(
        started:match(" file.txt$") and reopened:match(" f50.txt$") and unchanged == reopened,
        vim.inspect({ started, reopened, unchanged })
    )
end

-- Without a ref, back against the configured base rather than the last one given.
function T.review_without_a_ref_goes_back_to_the_configured_base()
    setup()
    require("review").start("HEAD")
    local given = require("review.session").base_ref
    require("review").start()
    local after = require("review.session").base_ref
    teardown()
    assert(given == "HEAD" and after == "dev", vim.inspect({ given, after }))
end

-- One panel, which moves to the tab it is toggled or the review started in.
function T.the_panel_opens_in_the_tab_it_is_toggled_in()
    local _, _, panel_buf = setup()
    vim.cmd.tabnew()
    require("review").panel()
    local toggled = vim.fn.win_findbuf(panel_buf)
    local in_toggled = vim.api.nvim_get_current_buf() == panel_buf
    vim.cmd.tabnew()
    require("review").start()
    local started = vim.fn.win_findbuf(panel_buf)
    local in_started = vim.api.nvim_get_current_buf() == panel_buf
    vim.cmd("silent! tabonly")
    teardown()
    assert(#toggled == 1 and in_toggled, vim.inspect({ toggled, in_toggled }))
    assert(#started == 1 and in_started, vim.inspect({ started, in_started }))
end

-- Like a file removed by another program while the panel was closed, which leaves the review as the branch added it.
function T.reopening_the_panel_shows_what_changed_while_closed()
    local _, _, panel_buf = setup()
    local function listed()
        return vim.tbl_contains(vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false), " f1.txt")
    end
    local before = listed()
    require("review").panel()
    os.remove("f1.txt")
    require("review").panel()
    local gone = vim.wait(1000, function()
        return not listed()
    end)
    teardown()
    assert(before and gone, vim.inspect({ before, gone }))
end

-- Scrolling without moving, like zz, leaves the first header shown.
function T.centering_keeps_the_first_header()
    local _, panel = setup()
    vim.api.nvim_set_current_win(panel)
    vim.api.nvim_win_set_cursor(panel, { 1, 0 })
    h.flush()
    vim.cmd("normal! zz")
    -- The main loop fires it, which tests do not reach.
    vim.api.nvim_exec_autocmds("WinScrolled", { buffer = vim.api.nvim_get_current_buf() })
    h.flush()
    local topfill = vim.fn.winsaveview().topfill
    teardown()
    assert(topfill == 1, topfill)
end

-- Like after a reload redrew it, the header shows in the panel, not in the window the cursor is in.
function T.the_panel_scrolling_from_another_window_shows_its_header_there()
    local main, panel, panel_buf = setup()
    vim.api.nvim_set_current_win(main)
    vim.cmd.enew()
    vim.api.nvim_win_call(panel, function()
        vim.fn.winrestview({ topline = 1, topfill = 0 })
    end)
    -- As the main loop runs it, in the current window: exec_autocmds would go to the panel's.
    for _, autocmd in
        ipairs(vim.api.nvim_get_autocmds({ event = "WinScrolled", buffer = panel_buf }))
    do
        autocmd.callback({ event = "WinScrolled", buf = panel_buf, match = tostring(panel) })
    end
    local main_topfill = vim.fn.winsaveview().topfill
    local panel_topfill = vim.api.nvim_win_call(panel, vim.fn.winsaveview).topfill
    teardown()
    assert(main_topfill == 0 and panel_topfill == 1, vim.inspect({ main_topfill, panel_topfill }))
end

function T.a_first_review_lists_the_files_as_a_tree()
    local _, panel, panel_buf = setup()
    local dots = vim.tbl_filter(function(mark)
        return mark[4].virt_text and mark[4].virt_text[1][2] == "ReviewNew"
    end, h.marks(panel_buf, "review_panel", 1, vim.api.nvim_buf_line_count(panel_buf)))
    -- Opened on file.txt, further down.
    vim.api.nvim_win_set_cursor(panel, { 1, 0 })
    require("review.ui.panel").refresh()
    local topfill = vim.api.nvim_win_call(panel, vim.fn.winsaveview).topfill
    local function branch(row)
        vim.api.nvim_win_set_cursor(panel, { row, 0 })
        return vim.api.nvim_eval_statusline(
            vim.wo[panel].statuscolumn,
            { winid = panel, use_statuscol_lnum = row }
        ).str
    end
    local first, last = branch(1), branch(vim.api.nvim_buf_line_count(panel_buf))
    teardown()
    assert(#dots == 0, vim.inspect(dots))
    assert(topfill == 1, topfill)
    assert(
        first:find("├─", 1, true) and last:find("└─", 1, true),
        vim.inspect({ first, last })
    )
end

-- Like a toggle of relative numbers in the config, which sets them for every window with :set.
function T.setting_line_numbers_keeps_the_branches()
    local _, panel = setup()
    vim.o.relativenumber = true
    vim.o.statuscolumn = "%{v:relnum?v:relnum:v:lnum}"
    local shown = vim.api.nvim_eval_statusline(
        vim.wo[panel].statuscolumn,
        { winid = panel, use_statuscol_lnum = 1 }
    ).str
    local relative = vim.wo[panel].relativenumber
    vim.o.relativenumber, vim.o.statuscolumn = false, ""
    teardown()
    assert(shown:find("├─", 1, true) and not relative, vim.inspect({ shown, relative }))
end

function T.the_viewed_window_lists_reviewed_files_and_marking_there_brings_them_back()
    local options = require("review.config").options
    options.viewed.enabled = true
    local main, panel, panel_buf = setup()
    local viewed = vim.fn.win_getid(vim.fn.winnr("j"))
    local viewed_buf = vim.api.nvim_win_get_buf(viewed)
    local function count(buf)
        return #vim.tbl_filter(function(line)
            return line ~= ""
        end, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    end
    local all = count(panel_buf)
    local winbar = vim.wo[viewed].winbar
    local fillchars = vim.wo[panel].fillchars
    local winhighlight = vim.wo[viewed].winhighlight
    local height = vim.api.nvim_win_get_height(viewed)
    local column = height + vim.api.nvim_win_get_height(panel)
    h.press("gg")
    h.mark_reviewed()
    local after_dd = { count(panel_buf), count(viewed_buf) }
    local viewed_counts = vim.tbl_filter(function(mark)
        return mark[4].virt_text_pos == "right_align"
    end, h.marks(viewed_buf, "review_panel", 1, 1))
    vim.api.nvim_set_current_win(viewed)
    h.press("gg" .. h.key("open"))
    local opened = vim.api.nvim_get_current_win() == viewed
        and vim.api.nvim_win_get_buf(main) ~= panel_buf
    h.mark_reviewed()
    local after_back = { count(panel_buf), count(viewed_buf) }
    h.press(h.key("undo"))
    local after_undo = { count(panel_buf), count(viewed_buf) }
    vim.api.nvim_set_current_win(panel)
    require("review").panel()
    local closed = not vim.api.nvim_win_is_valid(viewed) and not vim.api.nvim_win_is_valid(panel)
    teardown()
    options.viewed.enabled = false
    assert(height == math.floor(column * options.viewed.height), vim.inspect({ height, column }))
    assert(
        fillchars:find("horiz: ,")
            and fillchars:find("diff: ,")
            and winhighlight == "DiffDelete:Normal",
        fillchars
    )
    assert(winbar:find("Viewed") and winbar:find(options.viewed.icon, 1, true), winbar)
    assert(after_dd[1] == all - 1 and after_dd[2] == 1, vim.inspect({ all, after_dd }))
    assert(#viewed_counts == 1, "no diff counts in the viewed window")
    assert(opened, "opening from the viewed window")
    assert(after_back[1] == all and after_back[2] == 0, vim.inspect(after_back))
    assert(after_undo[1] == all - 1 and after_undo[2] == 1, vim.inspect(after_undo))
    assert(closed, "windows left open")
end

function T.the_viewed_window_shows_the_diff_reviewed_not_the_total()
    local options = require("review.config").options
    options.viewed.enabled = true
    h.repo(h.lines(5), h.lines(6))
    local main, panel, panel_buf = h.review()
    local viewed_buf = vim.api.nvim_win_get_buf(vim.fn.win_getid(vim.fn.winnr("j")))
    h.mark_reviewed()
    vim.api.nvim_set_current_win(main)
    vim.cmd.edit("file.txt")
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { "line 7", "line 8" })
    vim.cmd("silent write")
    local back = vim.wait(2000, function()
        return vim.api.nvim_buf_get_lines(panel_buf, 0, 1, false)[1]:match("file.txt$") ~= nil
    end, 20)
    vim.api.nvim_set_current_win(panel)
    h.mark_reviewed()
    local counts
    for _, mark in ipairs(h.marks(viewed_buf, "review_panel", 1, 1)) do
        if mark[4].virt_text_pos == "right_align" then
            counts = mark[4].virt_text[1][1]
        end
    end
    teardown()
    options.viewed.enabled = false
    assert(back, "not back after the edit")
    assert(counts == " +2 ", vim.inspect(counts))
end

function T.opening_a_file_already_open_keeps_the_cursor()
    h.repo(h.lines(5), h.edit(h.lines(30), { [2] = "mod 2" }))
    local main, panel, panel_buf = h.review()
    h.mark_reviewed()
    vim.api.nvim_set_current_win(main)
    vim.cmd.edit("file.txt")
    vim.api.nvim_buf_set_lines(0, 24, 25, false, { "mod 25" })
    vim.cmd("silent write")
    vim.api.nvim_win_set_cursor(main, { 1, 0 })
    local back = vim.wait(2000, function()
        return vim.api.nvim_buf_get_lines(panel_buf, 0, 1, false)[1]:match("file.txt$") ~= nil
    end, 20)
    vim.api.nvim_set_current_win(panel)
    h.pick("file.txt")
    local cursor = vim.api.nvim_win_get_cursor(main)[1]
    teardown()
    assert(back and cursor == 1, vim.inspect({ back, cursor }))
end

function T.switching_the_review_keeps_the_panel_and_shows_the_new_files()
    local main, panel, panel_buf = setup()
    local before = #vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    local wins = vim.api.nvim_tabpage_list_wins(0)
    vim.api.nvim_set_current_win(main)
    require("review").start("HEAD")
    local after = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    local same = vim.api.nvim_win_is_valid(panel)
        and vim.api.nvim_win_get_buf(panel) == panel_buf
        and vim.deep_equal(vim.api.nvim_tabpage_list_wins(0), wins)
    teardown()
    assert(same, "panel reopened")
    assert(#after < before and after[1]:match("other.txt$"), vim.inspect({ before, after }))
end

function T.the_panel_cannot_be_split()
    local sizes = {}
    for _, viewed in ipairs({ false, true }) do
        require("review.config").options.viewed.enabled = viewed
        local _, panel = setup()
        local layout = vim.fn.winrestcmd()
        vim.api.nvim_set_current_win(panel)
        for _, split in ipairs({ "vsplit", "split", "new", "vnew" }) do
            vim.cmd(split)
            h.flush()
            table.insert(sizes, { split, viewed, vim.fn.winrestcmd() == layout })
        end
        sizes.focused = vim.api.nvim_get_current_win() == panel
        teardown()
    end
    require("review.config").options.viewed.enabled = false
    for _, size in ipairs(sizes) do
        assert(size[3], vim.inspect(sizes))
    end
    assert(sizes.focused, "focus left the panel")
end

function T.reviewing_files_hides_them_until_undone()
    local _, _, panel_buf = setup()
    local function names()
        return vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    end
    local all = #names()
    h.press("gg")
    h.mark_reviewed()
    local after_dd = #names()
    h.press("Vj" .. h.key("mark_reviewed"))
    local after_visual = #names()
    h.press(h.key("undo"))
    local after_undo = #names()
    h.press(h.key("redo"))
    local after_redo = #names()
    -- Reviewing more after an undo leaves nothing to redo.
    h.press(h.key("undo") .. "gg" .. h.key("mark_reviewed"):rep(2) .. h.key("redo"))
    local redo_cleared = #names()
    h.press("gg" .. h.key("mark_reviewed") .. "G")
    local done = h.marks(panel_buf, "review_panel_done", 1, 1)
    local winbar = require("review.ui.panel").winbar()
    teardown()
    assert(
        after_dd == all - 1 and after_visual == all - 3,
        vim.inspect({ all, after_dd, after_visual })
    )
    assert(after_undo == all - 1 and after_redo == all - 3, vim.inspect({ after_undo, after_redo }))
    assert(redo_cleared == all - 2, vim.inspect({ all, redo_cleared }))
    assert(#done == 1 and winbar:find("100%%"), vim.inspect({ done, winbar }))
end

function T.resetting_forgets_the_reviewed_files()
    local _, _, panel_buf = setup()
    local all = vim.api.nvim_buf_line_count(panel_buf)
    h.press("ggdj")
    local reviewed = vim.api.nvim_buf_line_count(panel_buf)
    vim.cmd("ReviewReset")
    local reset = vim.api.nvim_buf_line_count(panel_buf)
    teardown()
    h.review()
    local reloaded = vim.api.nvim_buf_line_count(vim.api.nvim_get_current_buf())
    teardown()
    assert(
        reviewed == all - 2 and reset == all and reloaded == all,
        vim.inspect({ all, reviewed, reset, reloaded })
    )
end

-- Whether the paths are of one file, as macOS's temporary directory is under a symlink, /var to /private/var.
local function same_file(a, b)
    return vim.uv.fs_realpath(a) == vim.uv.fs_realpath(b)
end

-- From a directory in the repo, only the files under it, by their path from there.
function T.reviewing_from_a_directory_lists_the_files_under_it()
    local root = h.repo(h.lines(5), h.lines(6))
    h.commit({ ["sub/inner.txt"] = { "a" } })
    vim.cmd.cd("sub")
    local main, panel, panel_buf = h.review()
    local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    vim.fn.cursor(1, 1)
    h.press(h.key("open"))
    local opened = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main))
    vim.api.nvim_set_current_win(panel)
    h.mark_reviewed()
    local reviewed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    local saved = vim.fn.readfile(root .. "/.git/review/branch..dev.json")[1]
    teardown()
    vim.cmd.cd(root)
    assert(#listed == 1 and listed[1]:match("inner.txt$"), vim.inspect(listed))
    assert(same_file(opened, root .. "/sub/inner.txt"), opened)
    assert(
        vim.deep_equal(reviewed, { "" }) and saved:find('"sub/inner.txt"', 1, true),
        vim.inspect({ reviewed, saved })
    )
end

-- Paths are from the cwd, so they follow it.
function T.changing_directory_keeps_opening_the_right_file()
    local root = h.repo(h.lines(5), h.lines(6))
    h.commit({ ["sub/inner.txt"] = { "a" } })
    local main, panel, panel_buf = h.review()
    vim.cmd.cd("sub")
    vim.api.nvim_set_current_win(panel)
    h.pick("inner.txt")
    local opened = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main))
    local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    teardown()
    vim.cmd.cd(root)
    assert(same_file(opened, root .. "/sub/inner.txt"), opened)
    assert(#listed == 1 and listed[1]:match("inner.txt$"), vim.inspect(listed))
end

-- Like Neovim's directory listing, which sets its buffer's cwd.
function T.a_buffer_cwd_keeps_the_review()
    h.repo(h.lines(5), h.lines(6))
    h.commit({ ["sub/inner.txt"] = { "a" } })
    local main, _, panel_buf = h.review()
    vim.api.nvim_set_current_win(main)
    vim.cmd("enew | bcd sub")
    local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    teardown()
    assert(#listed > 1, vim.inspect(listed))
end

-- Its progress and HEAD are its own.
function T.changing_to_another_repo_reviews_it()
    local other = h.repo(h.lines(5), h.lines(5))
    h.commit({ ["other.txt"] = { "a" } })
    h.repo(h.lines(5), h.lines(6))
    local _, _, panel_buf = h.review()
    vim.cmd.cd(other)
    local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    local git_dir = require("review.session").git_dir
    teardown()
    assert(same_file(git_dir, other .. "/.git"), git_dir)
    assert(#listed == 1 and listed[1]:match("other.txt$"), vim.inspect(listed))
end

-- Grouped by their first two directories, with any characters in their names.
function T.files_are_grouped_by_directory_whatever_their_names()
    h.repo(h.lines(5), h.lines(5))
    h.commit({ ["a/b/c/with space.txt"] = { "x" }, ["é.txt"] = { "x" } })
    local main, _, panel_buf = h.review()
    local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    local headers = vim.tbl_map(
        function(mark)
            return vim.trim(mark[4].virt_lines[1][1][1])
        end,
        vim.tbl_filter(function(mark)
            return mark[4].virt_lines ~= nil
        end, h.marks(panel_buf, "review_panel", 1, #listed))
    )
    h.pick("with space.txt")
    local opened = vim.api.nvim_win_get_buf(main)
    local name, lines =
        vim.api.nvim_buf_get_name(opened), vim.api.nvim_buf_get_lines(opened, 0, -1, false)
    local signed = #h.marks(opened, "review", 1, 1)
    teardown()
    assert(
        #listed == 2 and listed[1]:match("é.txt$") and listed[2]:match("with space.txt$"),
        vim.inspect(listed)
    )
    assert(
        #headers == 2 and not headers[1]:find("%w") and headers[2]:match(" a/b$"),
        vim.inspect(headers)
    )
    assert(
        name:match("a/b/c/with space.txt$") and lines[1] == "x" and signed == 1,
        vim.inspect({ name, lines, signed })
    )
end

-- A file under a directory replaced by a link is deleted, and a file replaced by a link stays selected,
-- though both open through the link as another listed file.
function T.files_replaced_by_links_select_their_own_row()
    h.repo(h.lines(5), h.lines(5))
    h.commit({
        ["a.txt"] = { "a" },
        ["b.txt"] = { "b" },
        ["d/u.txt"] = { "x" },
        ["e/u.txt"] = { "y" },
    })
    h.git("checkout", "-q", "dev")
    h.git("merge", "-q", "branch")
    h.git("checkout", "-q", "branch")
    os.remove("a.txt")
    vim.uv.fs_symlink("b.txt", "a.txt")
    h.write("b.txt", { "b2" })
    h.git("rm", "-rq", "d")
    vim.uv.fs_symlink("e", "d")
    h.write("e/u.txt", { "y2" })
    h.git("add", "-A")
    h.git("commit", "-qm", "links")
    local main, panel, panel_buf = h.review()
    local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    local selected = {}
    -- The targets first, as Neovim only opens a link as its target's buffer when that is loaded.
    -- Listed as d's then e's u.txt, so e's is the last row.
    for _, pick in ipairs({
        { "b.txt", "^\\S\\+ b.txt$" },
        { "a.txt", "a.txt -> b.txt$" },
        { "e/u.txt", "\\%$" },
        { "d/u.txt", "u.txt$" },
    }) do
        local name = pick[1]
        vim.api.nvim_set_current_win(panel)
        vim.fn.cursor(1, 1)
        vim.fn.cursor(vim.fn.search(pick[2], "c"), 1)
        h.press(h.key("open"))
        local mark = vim.iter(h.marks(panel_buf, "review_panel_selected", 1, 99)):find(function(m)
            return m[4].line_hl_group == "ReviewPanelLine"
        end)
        selected[name] = {
            row = mark and mark[2] + 1,
            line = vim.fn.line("."),
            buf = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(main)),
        }
    end
    teardown()
    for name, at in pairs(selected) do
        assert(at.row == at.line, vim.inspect({ name, selected }))
    end
    assert(selected["d/u.txt"].buf:match("^review://d/u.txt$"), vim.inspect(selected))
    -- With where they link to, and a link icon for a file or a directory.
    assert(
        vim.tbl_contains(listed, "\u{eaee} a.txt -> b.txt")
            and vim.tbl_contains(listed, "\u{eaed} d -> e"),
        vim.inspect(listed)
    )
end

-- A narrow panel cuts the name short with a cell before the counts, and the branches before the progress.
function T.a_narrow_panel_keeps_a_cell_between_items()
    h.repo(h.lines(5), h.edit(h.lines(5), { [2] = "mod 2" }))
    h.git("branch", "a-long-base-branch-name", "dev")
    h.git("checkout", "-qb", "a-long-feature-branch-name")
    h.commit({ ["a_very_long_file_name_that_does_not_fit.txt"] = { "a", "b", "c" } })
    local _, _, panel_buf = h.review()
    require("review").start("a-long-base-branch-name")
    local panel = vim.fn.win_findbuf(panel_buf)[1]
    vim.api.nvim_win_set_width(panel, 22)
    h.input("<Ignore>")
    vim.cmd.redraw()
    local top, left = unpack(vim.fn.win_screenpos(panel))
    local function screen_row(row)
        local text = ""
        for col = left, left + vim.api.nvim_win_get_width(panel) - 1 do
            text = text .. vim.fn.screenstring(row, col)
        end
        return text
    end
    local winbar, rows = screen_row(top), {}
    for row = top + 1, top + 4 do
        table.insert(rows, screen_row(row))
    end
    teardown()
    local file_row = vim.iter(rows):find(function(row)
        return row:find("+3", 1, true)
    end)
    assert(file_row and file_row:find("%S +%+3 *$"), vim.inspect({ winbar, rows }))
    assert(winbar:find("%S +%d+%%"), vim.inspect({ winbar, rows }))
end

-- Right aligned, under the selected file's line highlight too, and nothing for a binary file. Untracked files
-- show as added, but ignored ones not at all.
function T.files_show_the_lines_they_added_and_removed()
    h.repo(h.lines(5), h.edit(h.lines(5), { [2] = "mod 2", [4] = false }))
    h.commit({
        ["added.txt"] = { "a", "b", "c" },
        ["binary.bin"] = "a\0b",
        [".gitignore"] = { "ignored.txt" },
    })
    h.write("untracked.txt", { "a", "b" })
    h.write("ignored.txt", { "a" })
    local _, _, panel_buf = h.review("file.txt")
    local listed = table.concat(vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false), "\n")
    local function counts(name)
        local row = vim.iter(ipairs(vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)))
            :find(function(_, line)
                return vim.endswith(line, name)
            end)
        for _, mark in ipairs(h.marks(panel_buf, "review_panel", row, row)) do
            if mark[4].virt_text_pos == "right_align" then
                return mark[4].virt_text, mark[4].hl_mode
            end
        end
    end
    local file, mode = counts("file.txt")
    local added, binary, untracked =
        counts("added.txt"), counts("binary.bin"), counts("untracked.txt")
    teardown()
    assert(mode == "combine", vim.inspect(mode))
    assert(
        vim.deep_equal(file, { { " +1 ", "ReviewPanelAdded" }, { "-2 ", "ReviewPanelRemoved" } }),
        vim.inspect(file)
    )
    assert(vim.deep_equal(added, { { " +3 ", "ReviewPanelAdded" } }), vim.inspect(added))
    assert(binary == nil, vim.inspect(binary))
    assert(vim.deep_equal(untracked, { { " +2 ", "ReviewPanelAdded" } }), vim.inspect(untracked))
    assert(not listed:find("ignored.txt", 1, true), listed)
end

-- Changed lines, committed or not, so a small file left is a little of the review, and a binary file counts as one.
function T.progress_counts_the_lines_reviewed()
    h.repo(h.lines(5), h.lines(6))
    h.commit({ ["other.txt"] = { "a", "b", "c" }, ["binary.bin"] = "a\0b" })
    h.write("file.txt", h.lines(8))
    h.review()
    local panel = require("review.ui.panel")
    local function percent()
        return panel.winbar():match("(%d+)%%%%")
    end
    local before = percent()
    vim.fn.cursor(vim.fn.search("other.txt$"), 1)
    h.mark_reviewed()
    local after = percent()
    teardown()
    assert(before == "0" and after == "42", vim.inspect({ before, after }))
end

-- Else the bar jumps from 0 to 100 at the last one.
function T.progress_counts_files_only_changed_locally()
    h.repo(h.lines(5), h.lines(5))
    h.git("checkout", "-q", "dev")
    h.commit({ ["other.txt"] = { "a" }, ["more.txt"] = { "a" } })
    h.git("checkout", "-q", "branch")
    h.git("merge", "-q", "--no-edit", "dev")
    for _, name in ipairs({ "file.txt", "other.txt", "more.txt" }) do
        h.write(
            name,
            name == "file.txt" and h.edit(h.lines(5), { [2] = "changed" }) or { "changed" }
        )
    end
    h.review()
    local panel = require("review.ui.panel")
    local function percent()
        return panel.winbar():match("(%d+)%%%%")
    end
    local before = percent()
    h.press("gg")
    h.mark_reviewed()
    local after = percent()
    teardown()
    assert(before == "0" and after == "33", vim.inspect({ before, after }))
end

function T.the_percentage_can_be_hidden()
    h.repo(h.lines(5), h.lines(6))
    h.review()
    local options = require("review.config").options
    options.percent = false
    local winbar = require("review.ui.panel").winbar()
    options.percent = true
    teardown()
    assert(not winbar:find("%%%%") and winbar:find("󰝦", 1, true), vim.inspect(winbar))
end

function T.an_empty_review_is_done()
    h.repo(h.lines(5), h.lines(5))
    local _, _, panel_buf = h.review()
    local message = h.marks(panel_buf, "review_panel_done", 1, 1)[1][4].virt_lines
    local winbar = require("review.ui.panel").winbar()
    teardown()
    assert(
        message[#message][2][1] == "Nothing to review"
            and not winbar:find("%%%%")
            and winbar:find("󰪥", 1, true),
        vim.inspect({ message, winbar })
    )
end

-- Alone, the panel opens files in a new window next to it.
function T.opening_from_a_lone_panel_opens_a_window()
    h.repo(h.lines(5), h.lines(6))
    local _, panel, panel_buf = h.review()
    vim.cmd("only")
    h.press(h.key("open"))
    local wins = vim.api.nvim_tabpage_list_wins(0)
    local other = wins[1] == panel and wins[2] or wins[1]
    local opened = other and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(other))
    local kept = vim.api.nvim_win_get_buf(panel) == panel_buf
    teardown()
    assert(#wins == 2 and kept and opened:match("file.txt$"), vim.inspect({ wins, kept, opened }))
end

-- Pinned, so :only in a file keeps it, while closing it by its own window still works.
function T.only_in_a_file_keeps_the_panel()
    h.repo(h.lines(5), h.lines(6))
    local main, panel = h.review("file.txt")
    vim.api.nvim_set_current_win(main)
    vim.cmd("silent! only")
    local kept = vim.api.nvim_win_is_valid(panel)
    teardown()
    assert(kept, "the panel closed")
end

-- The last window cannot close, so it leaves the panel for an empty buffer.
function T.closing_a_lone_panel_leaves_an_empty_buffer()
    h.repo(h.lines(5), h.lines(6))
    local _, _, panel_buf = h.review()
    vim.cmd("only")
    teardown()
    local shown = vim.api.nvim_get_current_buf()
    assert(shown ~= panel_buf and vim.bo[shown].filetype == "", vim.inspect({ shown, panel_buf }))
end

-- What the saved state has of use is kept, the rest ignored, and an emptied state saves and loads again.
function T.broken_saved_state_loads_what_it_can()
    h.repo(h.lines(5), h.lines(6))
    vim.fn.mkdir(".git/review", "p")
    local saved = {
        "not json",
        "5",
        '{"reviewed": 5, "seen": "x", "undo": [1, {"changes": {}}, {"changes": {"file.txt": {"reviewed": "x", "seen": true}}}]}',
    }
    for _, text in ipairs(saved) do
        vim.fn.writefile({ text }, ".git/review/branch..dev.json")
        local _, _, panel_buf = h.review()
        local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
        vim.v.errmsg = ""
        -- Errors in mappings only show as messages.
        vim.cmd("silent! normal uuuddu")
        assert(vim.v.errmsg == "", text .. ": " .. vim.v.errmsg)
        local undone = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
        teardown()
        _, _, panel_buf = h.review()
        local reloaded = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
        teardown()
        assert(
            #listed == 1 and vim.deep_equal(listed, undone) and vim.deep_equal(listed, reloaded),
            vim.inspect({ text, listed, undone, reloaded })
        )
    end
end

function T.a_commit_sha_works_as_the_base()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "changed" }))
    local session = require("review.session")
    assert(session.start(vim.trim(h.git("rev-parse", "dev"))), "not started")
    assert(#session.files == 1 and session.files[1].path == "file.txt", vim.inspect(session.files))
    session.stop()
end

-- The winbar is a statusline format, where % starts an item.
function T.a_percent_in_the_branch_shows_as_is()
    h.repo(h.lines(5), h.lines(6))
    h.git("checkout", "-qb", "fix-100%")
    local _, panel = h.review()
    local shown =
        vim.api.nvim_eval_statusline(vim.wo[panel].winbar, { winid = panel, use_winbar = true }).str
    teardown()
    assert(shown:find("fix-100%", 1, true), shown)
end

return T
