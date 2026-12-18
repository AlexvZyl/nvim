local h = require("tests.helpers")
local anchor = require("review.forge.anchor")
local config = require("review.config")
local Diff = require("review.data.diff")
local Mock = require("review.forge.integrations.mock")
local Text = require("review.data.text")

local T = {}

-- Anchor

local function new_lines(old, new)
    local diff = Diff.new(
        Text.new(table.concat(old, "\n") .. "\n"),
        Text.new(table.concat(new, "\n") .. "\n")
    )
    local lines = {}
    for line = 1, #old do
        lines[line] = anchor.new_line(diff, line) or false
    end
    return lines
end

function T.lines_shift_past_lines_added_above()
    local lines = new_lines(h.lines(4), h.edit(h.lines(4), { [2] = { "line 2", "new", "new" } }))
    assert(vim.deep_equal(lines, { 1, 2, 5, 6 }), vim.inspect(lines))
end

function T.lines_shift_past_lines_deleted_above()
    local lines = new_lines(h.lines(4), h.edit(h.lines(4), { [2] = false }))
    assert(vim.deep_equal(lines, { 1, false, 2, 3 }), vim.inspect(lines))
end

function T.changed_lines_have_no_new_line()
    local lines =
        new_lines(h.lines(4), h.edit(h.lines(4), { [2] = "changed", [3] = { "changed", "more" } }))
    assert(vim.deep_equal(lines, { 1, false, false, 5 }), vim.inspect(lines))
end

-- Threads

local forge = function()
    return require("review.forge")
end

local function head()
    return vim.trim(h.git("rev-parse", "HEAD"))
end

local function thread(line, body, fields)
    local comments = { { author = "reviewer", body = body } }
    return vim.tbl_extend("force", {
        id = line,
        path = "file.txt",
        line = line,
        commit = head(),
        resolved = false,
        comments = comments,
    }, fields or {})
end

local function store(requests)
    local git_dir = vim.trim(h.git("rev-parse", "--absolute-git-dir"))
    Mock.write(git_dir .. "/review/mock-forge.json", { requests = requests })
end

local function wait_for_threads()
    vim.wait(1000, function()
        return #forge().threads > 0 or forge().missing_reason ~= nil
    end)
end

-- Reviews file.txt with threads on and the branch's pull request having the threads, the mock answering changes
-- after the delay, by default at once. Returns its buffer and the panel's.
local function review(threads, mock_delay)
    store({ { id = 1, branch = "branch", threads = threads } })
    config.options.forge.enabled = true
    config.options.forge.mock_delay = mock_delay or 0
    -- Shown, as most tests have one.
    config.options.forge.show_resolved = true
    local main, _, panel_buf = h.review("file.txt")
    wait_for_threads()
    return vim.api.nvim_win_get_buf(main), panel_buf
end

-- The messages notified while running the function, with their levels.
local function notified(fn)
    local messages, notify = {}, vim.notify
    vim.notify = function(message, level)
        table.insert(messages, { message = message, level = level })
    end
    local ok, err = pcall(fn)
    vim.notify = notify
    assert(ok, err)
    return messages
end

local default_border = vim.deepcopy(config.options.forge.border)

-- Cells from the thread's left edge to its text: the rail, then two spaces.
local function text_col_in_thread()
    return vim.fn.strdisplaywidth(config.options.forge.rail.left .. "  ")
end

-- Where the current window's text starts on screen, after its columns.
local function text_left()
    return vim.fn.win_screenpos(0)[2] + vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff
end

local function finish()
    require("review").stop()
    config.options.forge.enabled = false
    config.options.forge.show_resolved = false
    config.options.forge.border = vim.deepcopy(default_border)
end

-- Rows the border takes on the side, none when empty.
local function border_rows(side)
    return config.options.forge.border[side] ~= "" and 1 or 0
end

-- In the threads' highlights, the rail's over the line's background too.
local function is_rail(chunk)
    for _, group in ipairs(type(chunk[2]) == "table" and chunk[2] or { chunk[2] }) do
        if type(group) == "string" and group:match("^ReviewThread") then
            return true
        end
    end
    return false
end

-- The group over the others of a chunk's stack, like a placeholder's over the thread's text.
local function top_group(group)
    return type(group) == "table" and group[#group] or group
end

-- A rail row's text, without the closing rail and the rest of the row.
local function rail_row(chunks)
    local rail = vim.tbl_filter(is_rail, chunks)
    table.remove(rail)
    return table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
    end, rail))
end

-- The rows of the threads under the line, without their borders and the empty first and last row of each.
local function thread_rows(buf, line)
    local virt_lines, rows = h.marks(buf, "review_threads", line, line)[1][4].virt_lines, {}
    for _, rail in ipairs(require("review.ui.threads.marks").rails_on(buf, line)) do
        vim.list_extend(rows, virt_lines, rail.first_row + 1, rail.first_row + rail.rows - 2)
    end
    return rows
end

-- The first row of the first thread under the line, with the thread's icon and status.
local function top_row(buf, line)
    local rail = require("review.ui.threads.marks").rails_on(buf, line)[1]
    return h.marks(buf, "review_threads", line, line)[1][4].virt_lines[rail.first_row]
end

local function width_of(chunks)
    local width = 0
    for _, chunk in ipairs(chunks) do
        width = width + vim.fn.strdisplaywidth(chunk[1])
    end
    return width
end

-- A rail row's text without the rail and the status icon.
local function row_text(chunks)
    local options = config.options.forge
    -- Without the rail, and the selected icon after it.
    local text = vim.trim(vim.fn.strcharpart(rail_row(chunks), 1))
    if vim.startswith(text, options.selected_icon) then
        text = vim.trim(text:sub(#options.selected_icon + 1))
    end
    for _, icon in
        ipairs(
            vim.list_extend(
                { options.dirty_icon },
                options.sending_icons or require("shared").options.spinner.frames
            )
        )
    do
        if vim.endswith(text, icon) then
            text = vim.trim(text:sub(1, -#icon - 1))
        end
    end
    return text
end

-- What the threads under each line say, by line: their headers and lines, without the rail and the reply.
local function marked(buf)
    local by_line = {}
    for _, mark in ipairs(h.marks(buf, "review_threads", 1, vim.api.nvim_buf_line_count(buf))) do
        local line, texts = mark[2] + 1, {}
        for _, rail in ipairs(require("review.ui.threads.marks").rails_on(buf, line)) do
            local last = rail.prompt and rail.prompt.header_row - 1
                or rail.buttons and rail.buttons.row - 1
                or rail.first_row + rail.rows - 2
            for row = rail.first_row + 1, last do
                local text = row_text(mark[4].virt_lines[row])
                if text ~= "" then
                    table.insert(texts, text)
                end
            end
        end
        by_line[line] = texts
    end
    return by_line
end

-- The display width of each row of the rail under the line.
local function rail_widths(buf, line)
    return vim.tbl_map(function(chunks)
        return vim.fn.strdisplaywidth(rail_row(chunks))
    end, thread_rows(buf, line))
end

function T.threads_are_off_and_not_loaded_by_default()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    -- Unloaded, as other tests load them.
    for name in pairs(package.loaded) do
        if name:match("^review%.forge") or name:match("^review%.ui%.threads") then
            package.loaded[name] = nil
        end
    end
    h.review("file.txt")
    -- Nor by the thread keys, the picker or the statusline.
    vim.notify = function(...) end
    for _, call in ipairs({
        "next_thread",
        "prev_thread",
        "next_thread_end",
        "prev_thread_end",
        "toggle_threads",
        "pick_threads",
    }) do
        require("review")[call]()
    end
    local shown = require("review").threads_shown()
    local loaded = vim.tbl_filter(function(name)
        return name:match("^review%.forge") or name:match("^review%.ui%.threads")
    end, vim.tbl_keys(package.loaded))
    local command = vim.fn.exists(":ReviewThread")
    local has_group, autocmds = pcall(vim.api.nvim_get_autocmds, { group = "review_forge" })
    require("review").stop()
    assert(#loaded == 0 and command == 0 and not shown, vim.inspect({ loaded, command, shown }))
    assert(not has_group or #autocmds == 0, vim.inspect(autocmds))
end

function T.threads_show_under_their_line()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "\tmod 3" }))
    local buf = review({ thread(3, "Why?\nSecond line") })
    vim.bo[buf].tabstop = 4
    require("review.forge").load()
    wait_for_threads()
    vim.wait(100)
    local shown, chunks = marked(buf), top_row(buf, 3)
    finish()
    local icon = config.options.forge.thread_icon
    assert(
        vim.deep_equal(shown, { [3] = { "reviewer", "Why?", "Second line" } }),
        vim.inspect(shown)
    )
    -- At the top right, a space before the closing rail.
    assert(
        chunks[#chunks - 3][1] == icon
            and chunks[#chunks - 2][1] == " "
            and chunks[#chunks - 1][1] == config.options.forge.rail.right,
        vim.inspect(chunks)
    )
end

-- With review's statuscolumn, the sign runs down the wrapped line's rows but not its thread's.
function T.the_sign_runs_down_a_wrapped_line_but_not_its_thread()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = ("long "):rep(60) }))
    local statuscolumn, signcolumn = vim.o.statuscolumn, vim.o.signcolumn
    vim.o.statuscolumn = "%#LineNr# %*%{%v:lua.require'review'.statuscolumn()%}%s%=%{v:lnum}%*  "
    vim.o.signcolumn = "yes"
    local buf = review({ thread(10, "Changed") })
    local main = vim.fn.win_findbuf(buf)[1]
    require("review.forge").redraw(buf)
    h.flush()
    local sign_col = vim.fn.getwininfo(main)[1].wincol + 1
    local first, after = vim.fn.screenpos(main, 10, 1).row, vim.fn.screenpos(main, 11, 1).row
    local line_rows = vim.fn.screenpos(main, 10, 300).row - first + 1
    local signs = {}
    for row = first, after do
        table.insert(signs, vim.fn.screenstring(row, sign_col))
    end
    finish()
    vim.o.statuscolumn, vim.o.signcolumn = statuscolumn, signcolumn
    assert(#signs > line_rows + 1, vim.inspect(signs))
    for i, sign in ipairs(signs) do
        local committed = config.options.signs.committed
        assert((sign == committed) == (i <= line_rows), vim.inspect(signs))
    end
end

-- Left aligned, like GitLab's threads: the rail on the window's first cell, over the statuscolumn, in the threads'
-- colour, and the section's window with it.
function T.threads_start_at_the_windows_first_cell()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = "mod 10" }))
    local number, signcolumn = vim.o.number, vim.o.signcolumn
    vim.o.number, vim.o.signcolumn = true, "yes"
    local buf = review({ thread(10, "Changed") })
    local main = vim.fn.win_findbuf(buf)[1]
    local first = thread_rows(buf, 10)[1][1]
    vim.api.nvim_set_current_win(main)
    h.input("10G")
    h.input("j")
    local window_col = text_left() - vim.fn.win_screenpos(main)[2]
    local text_col = text_col_in_thread()
    vim.api.nvim_set_current_win(main)
    local textoff = vim.fn.getwininfo(main)[1].textoff
    finish()
    vim.o.number, vim.o.signcolumn = number, signcolumn
    assert(
        textoff > 3
            and first[1] == config.options.forge.rail.left
            and vim.deep_equal(first[2], { "ReviewThread", "ReviewThreadRail" }),
        vim.inspect({ textoff, first })
    )
    assert(window_col == text_col, vim.inspect({ window_col, text_col }))
    local rail_hl = vim.api.nvim_get_hl(0, { name = "ReviewThreadRail", link = false })
    local thread_hl = vim.api.nvim_get_hl(0, { name = "ReviewThread", link = false })
    assert(rail_hl.fg == thread_hl.fg and rail_hl.bg == nil, vim.inspect(rail_hl))
end

-- With rail_col, the rail moves right by that many cells, like to a statuscolumn's sign, and the section's window
-- with it.
function T.rail_col_moves_the_rail_right()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = "mod 10" }))
    config.options.forge.rail_col = 1
    config.options.forge.border = { top = "━", bottom = "" }
    local buf = review({ thread(10, "Changed") })
    local main = vim.fn.win_findbuf(buf)[1]
    local rows = h.marks(buf, "review_threads", 10, 10)[1][4].virt_lines
    vim.api.nvim_set_current_win(main)
    h.input("10G")
    h.input("j")
    local window_col = text_left() - vim.fn.win_screenpos(main)[2]
    vim.api.nvim_set_current_win(main)
    finish()
    config.options.forge.rail_col = 0
    config.options.forge.border = { top = "", bottom = "" }
    for _, row in ipairs(rows) do
        assert(vim.deep_equal(row[1], { " ", "Normal" }), vim.inspect(row))
    end
    assert(rows[2][2][1] == config.options.forge.rail.left, vim.inspect(rows[2]))
    local text_col = 1 + text_col_in_thread()
    assert(window_col == text_col, vim.inspect({ window_col, text_col }))
end

-- Like git's blobs, without carriage returns, as the buffer has none, also read from disk when not loaded. Nor
-- with a byte order mark, which git keeps.
function T.threads_on_a_file_with_carriage_returns_are_not_outdated()
    local crlf = table.concat(h.lines(5), "\r\n") .. "\r\n"
    h.repo(crlf, (crlf:gsub("line 3", "mod 3")))
    h.commit({ ["unloaded.txt"] = crlf })
    local buf = review({
        thread(3, "Fine", { id = 1 }),
        thread(3, "Unloaded", { id = 2, path = "unloaded.txt", commit = head() }),
    })
    local shown, format = marked(buf), vim.bo[buf].fileformat
    require("review").threads()
    local listed = vim.tbl_map(function(item)
        return item.text
    end, vim.fn.getqflist())
    vim.cmd.cclose()
    finish()
    assert(format == "dos", format)
    assert(vim.deep_equal(shown, { [3] = { "reviewer", "Fine" } }), vim.inspect(shown))
    assert(vim.deep_equal(listed, { "reviewer: Fine", "reviewer: Unloaded" }), vim.inspect(listed))
    local bom = "\239\187\191"
    h.repo(bom .. "a\nb\nc\n", bom .. "a\nchanged\nc\n")
    buf = review({ thread(1, "Fine") })
    shown = marked(buf)
    finish()
    assert(vim.deep_equal(shown, { [1] = { "reviewer", "Fine" } }), vim.inspect(shown))
end

-- Reviewing from a directory, threads above it are listed by their path from it.
function T.listing_threads_from_a_directory_finds_files_outside_it()
    local root = h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.commit({ ["sub/inner.txt"] = { "a" } })
    store({ { id = 1, branch = "branch", threads = { thread(3, "Up here") } } })
    config.options.forge.enabled = true
    config.options.forge.mock_delay = 0
    vim.cmd.cd("sub")
    h.review()
    wait_for_threads()
    require("review").threads()
    local item = vim.fn.getqflist()[1]
    local listed = item and vim.api.nvim_buf_get_name(item.bufnr)
    vim.cmd.cclose()
    finish()
    vim.cmd.cd(root)
    assert(
        listed and vim.uv.fs_realpath(listed) == vim.uv.fs_realpath(root .. "/file.txt"),
        vim.inspect(listed)
    )
end

-- Like a comment on a whole file, which has no line to show under.
function T.threads_without_a_line_are_skipped()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Here", { id = 1 }), thread(nil, "File", { id = 2 }) })
    local shown, active = marked(buf), forge().active()
    finish()
    assert(active, "threads stopped")
    assert(vim.deep_equal(shown, { [3] = { "reviewer", "Here" } }), vim.inspect(shown))
end

-- Like when the file got shorter in ways the diff does not tell.
function T.threads_outside_the_file_show_on_its_first_or_last_line()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(0, "Before", { id = 1 }), thread(99, "After", { id = 2 }) })
    local shown = vim.tbl_keys(marked(buf))
    table.sort(shown)
    require("review").threads()
    local listed = vim.tbl_map(function(item)
        return item.lnum
    end, vim.fn.getqflist())
    vim.cmd.cclose()
    local active = forge().active()
    finish()
    assert(active, "threads stopped")
    assert(vim.deep_equal(shown, { 1, 5 }), vim.inspect(shown))
    assert(vim.deep_equal(listed, { 1, 5 }), vim.inspect(listed))
end

-- Past local changes, and moving with edits.
function T.threads_follow_their_line_past_local_changes()
    h.repo(
        h.lines(5),
        h.edit(h.lines(5), { [3] = "mod 3" }),
        h.edit(h.edit(h.lines(5), { [3] = "mod 3" }), { [1] = { "new", "line 1" } })
    )
    local buf = review({ thread(3, "Moved") })
    local past_local = vim.tbl_keys(marked(buf))
    h.keys("ggOnew")
    local edited = vim.tbl_keys(marked(buf))
    finish()
    assert(
        vim.deep_equal(past_local, { 4 }) and vim.deep_equal(edited, { 5 }),
        vim.inspect({ past_local, edited })
    )
end

-- At what replaced their line, as the panel counts them, and those at a commit not fetched, like after others pushed
-- to the pull request, at their line.
function T.outdated_threads_show_where_their_line_was_and_say_so()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = { "mod 3", "more" } }))
    local base = vim.trim(h.git("rev-parse", "dev"))
    local buf = review({
        thread(3, "Old", { id = 1, commit = base }),
        thread(5, "Current", { id = 2, resolved = true }),
        thread(6, "Pushed", { id = 3, commit = ("f"):rep(40) }),
    })
    local shown = marked(buf)
    local tops = { row_text(top_row(buf, 3)), row_text(top_row(buf, 5)), row_text(top_row(buf, 6)) }
    require("review").threads()
    local listed = vim.tbl_map(function(item)
        return { item.lnum, item.text }
    end, vim.fn.getqflist())
    vim.cmd.cclose()
    finish()
    local options = config.options.forge
    local expected = {
        [3] = { "reviewer", "Old" },
        [5] = { "reviewer", "Current" },
        [6] = { "reviewer", "Pushed" },
    }
    assert(vim.deep_equal(shown, expected), vim.inspect(shown))
    -- Their icons in the top row.
    assert(
        vim.deep_equal(
            tops,
            { options.outdated_icon, options.resolved_icon, options.outdated_icon }
        ),
        vim.inspect(tops)
    )
    assert(
        vim.deep_equal(listed, {
            { 3, "[outdated] reviewer: Old" },
            { 5, "[resolved] reviewer: Current" },
            { 6, "[outdated] reviewer: Pushed" },
        }),
        vim.inspect(listed)
    )
end

-- Fetched later, the next load places them by it.
function T.threads_at_a_commit_fetched_later_follow_their_line()
    h.repo(
        h.lines(5),
        h.edit(h.lines(5), { [3] = "mod 3" }),
        h.edit(h.lines(5), { [1] = { "new", "line 1" }, [3] = "mod 3" })
    )
    -- A commit made again the same, so with the same hash, once its object is gone.
    local function make_commit()
        local tree = vim.trim(h.git("write-tree"))
        local result = vim.system(
            { "git", "commit-tree", tree, "-m", "pushed" },
            { text = true, env = { GIT_AUTHOR_DATE = "@0 +0000", GIT_COMMITTER_DATE = "@0 +0000" } }
        ):wait()
        return vim.trim(result.stdout)
    end
    local commit = make_commit()
    local git_dir = vim.trim(h.git("rev-parse", "--absolute-git-dir"))
    os.remove(("%s/objects/%s/%s"):format(git_dir, commit:sub(1, 2), commit:sub(3)))
    local buf = review({ thread(3, "Pushed", { commit = commit }) })
    local before = vim.tbl_keys(marked(buf))
    make_commit()
    require("review").refresh():wait()
    vim.wait(1000, function()
        return marked(buf)[4] ~= nil
    end)
    local after = vim.tbl_keys(marked(buf))
    finish()
    assert(
        vim.deep_equal(before, { 3 }) and vim.deep_equal(after, { 4 }),
        vim.inspect({ before, after })
    )
end

-- Not by a pattern, which "e.txt" is of the loaded "file.txt".
function T.listing_reads_a_file_not_loaded_from_disk_not_a_buffer_its_name_matches()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.commit({ ["e.txt"] = { "a", "b", "c", "d" } })
    local buf = review({ thread(3, "In e", { path = "e.txt" }) })
    assert(vim.api.nvim_buf_get_name(buf):match("file.txt$"))
    require("review").threads()
    local listed = vim.tbl_map(function(item)
        return { item.lnum, item.text }
    end, vim.fn.getqflist())
    vim.cmd.cclose()
    finish()
    assert(vim.deep_equal(listed, { { 3, "reviewer: In e" } }), vim.inspect(listed))
end

function T.resolved_threads_are_hidden_unless_shown()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Open"), thread(5, "Done", { id = 5, resolved = true }) })
    local shown = vim.tbl_keys(marked(buf))
    config.options.forge.show_resolved = false
    require("review.forge").redraw(buf)
    local hidden = vim.tbl_keys(marked(buf))
    finish()
    table.sort(shown)
    assert(vim.deep_equal(shown, { 3, 5 }), vim.inspect(shown))
    assert(vim.deep_equal(hidden, { 3 }), vim.inspect(hidden))
end

function T.toggling_hides_the_threads_and_shows_them_again()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    require("review").toggle_threads()
    local hidden, said_hidden = vim.tbl_keys(marked(buf)), require("review").threads_shown()
    require("review").toggle_threads()
    local shown, said_shown = vim.tbl_keys(marked(buf)), require("review").threads_shown()
    finish()
    assert(
        vim.deep_equal(hidden, {}) and vim.deep_equal(shown, { 3 }),
        vim.inspect({ hidden, shown })
    )
    assert(said_hidden == false and said_shown == true, vim.inspect({ said_hidden, said_shown }))
end

-- A setting like the view, toggled without a review too, and kept for the next.
function T.threads_toggle_without_a_review()
    local review = require("review")
    review.stop()
    config.options.forge.enabled = true
    local notify, warned = vim.notify, nil
    vim.notify = function(message)
        warned = message
    end
    review.toggle_threads()
    local off = review.threads_shown()
    review.toggle_threads()
    local on = review.threads_shown()
    vim.notify = notify
    config.options.forge.enabled = false
    assert(warned == nil, warned)
    assert(off == false and on == true, vim.inspect({ off, on }))
end

-- Off the screen too when cut off at the window's bottom, which a redraw alone leaves drawn.
function T.toggling_off_clears_a_thread_cut_off_at_the_bottom()
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = "mod 50" }))
    local buf = review({ thread(50, "Why?") })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.flush()
    local height = vim.api.nvim_win_get_height(main)
    h.place(50, height - 8)
    h.flush()
    local top, left = unpack(vim.fn.win_screenpos(main))
    local function screen()
        vim.cmd.redraw()
        local text = ""
        for row = top, top + height - 1 do
            for col = left, left + vim.api.nvim_win_get_width(main) - 1 do
                text = text .. vim.fn.screenstring(row, col)
            end
        end
        return text
    end
    local before = screen()
    require("review").toggle_threads()
    local after = screen()
    require("review").toggle_threads()
    finish()
    assert(before:find("Why?", 1, true), before)
    assert(not after:find("Why?", 1, true), after)
end

-- The counts at the end of the file's panel row.
local function panel_counts(panel_buf, name)
    for i, text in ipairs(vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)) do
        if text:match(name .. "$") then
            for _, mark in ipairs(h.marks(panel_buf, "review_panel", i, i)) do
                if mark[4].virt_text_pos == "right_align" then
                    return table.concat(vim.tbl_map(function(chunk)
                        return chunk[1]
                    end, mark[4].virt_text))
                end
            end
        end
    end
end

function T.the_panel_counts_the_unresolved_threads_of_each_file()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.commit({ ["other.txt"] = h.lines(3) })
    local base = vim.trim(h.git("rev-parse", "dev"))
    local _, panel_buf = review({
        thread(3, "Open", { id = 1 }),
        thread(3, "Outdated", { id = 2, commit = base }),
        thread(5, "Done", { id = 3, resolved = true }),
    })
    local file, other = panel_counts(panel_buf, "file.txt"), panel_counts(panel_buf, "other.txt")
    finish()
    assert(file == " " .. config.options.forge.thread_icon .. " 2 +1 -1 ", vim.inspect(file))
    assert(other == " +3 ", vim.inspect(other))
end

function T.a_reviewed_file_with_open_threads_stays_in_the_panel_with_only_the_thread_count()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.commit({ ["other.txt"] = h.lines(3) })
    local _, panel_buf = review({ thread(3, "Open", { id = 1 }) })
    local panel = vim.fn.win_getid(1)
    vim.api.nvim_set_current_win(panel)
    h.pick("other.txt")
    h.mark_reviewed()
    h.pick("file.txt")
    h.mark_reviewed()
    h.flush()
    local listed = vim.api.nvim_buf_get_lines(panel_buf, 0, -1, false)
    local file, other = panel_counts(panel_buf, "file.txt"), panel_counts(panel_buf, "other.txt")
    finish()
    assert(#listed == 1 and listed[1]:match("file.txt$"), vim.inspect(listed))
    assert(file == " " .. config.options.forge.thread_icon .. " 1 ", vim.inspect(file))
    assert(other == nil, vim.inspect(other))
end

function T.threads_have_the_virtual_lines_background()
    vim.api.nvim_set_hl(0, "DiagnosticVirtualLinesInfo", { fg = "#0000ff", bg = "#111111" })
    config.set_highlights()
    vim.api.nvim_set_hl(0, "Normal", { fg = "#ffffff" })
    config.set_highlights()
    local rail_hl = vim.api.nvim_get_hl(0, { name = "ReviewThread", link = false })
    local text_hl = vim.api.nvim_get_hl(0, { name = "ReviewThreadText", link = false })
    vim.cmd("hi clear DiagnosticVirtualLinesInfo | hi clear Normal")
    config.set_highlights()
    -- A blue rail, white text.
    assert(rail_hl.fg == 0x0000ff and text_hl.fg == 0xffffff, vim.inspect({ rail_hl, text_hl }))
    assert(rail_hl.bg == 0x111111 and text_hl.bg == 0x111111, vim.inspect({ rail_hl, text_hl }))
end

-- Placeholders link to Comment, which has no background, so they go over the threads'.
function T.placeholders_keep_the_threads_background()
    vim.api.nvim_set_hl(0, "DiagnosticVirtualLinesInfo", { fg = "#0000ff", bg = "#111111" })
    config.set_highlights()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    require("review").reply()
    vim.cmd.stopinsert()
    local backgrounds = {}
    for _, row in ipairs(h.marks(buf, "review_threads", 3, 3)[1][4].virt_lines) do
        for _, chunk in ipairs(row) do
            if vim.startswith(chunk[1], "Reply") then
                -- The last group with a background gives it.
                local bg
                for _, group in ipairs(type(chunk[2]) == "table" and chunk[2] or { chunk[2] }) do
                    bg = vim.api.nvim_get_hl(0, { name = group, link = false }).bg or bg
                end
                table.insert(backgrounds, bg or "none")
            end
        end
    end
    finish()
    vim.cmd("hi clear DiagnosticVirtualLinesInfo")
    config.set_highlights()
    assert(vim.deep_equal(backgrounds, { 0x111111 }), vim.inspect(backgrounds))
end

function T.every_comment_shows_under_its_author()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local replied = thread(3, "Why?")
    table.insert(replied.comments, { author = "you", body = "Because" })
    local buf = review({ replied })
    local shown = marked(buf)
    finish()
    assert(vim.deep_equal(shown[3], { "reviewer", "Why?", "you", "Because" }), vim.inspect(shown))
end

-- Only the rail has the threads' background, the rest of the row none, on a changed line too.
function T.the_row_after_the_rail_has_no_background()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    vim.o.number = true
    local buf = review({ thread(3, "Changed"), thread(5, "Unchanged", { id = 5 }) })
    local changed, unchanged =
        h.marks(buf, "review_threads", 3, 3)[1][4], h.marks(buf, "review_threads", 5, 5)[1][4]
    local window_width = vim.api.nvim_win_get_width(0)
    vim.o.number = false
    finish()
    local row, plain = changed.virt_lines[2], unchanged.virt_lines[2]
    assert(
        changed.virt_lines_leftcol and row[#row][2] == nil and plain[#plain][2] == nil,
        vim.inspect({ row, plain })
    )
    assert(width_of(row) == window_width, width_of(row) .. " " .. window_width)
end

function T.short_threads_are_as_wide_as_the_min_width_in_columns_or_a_ratio()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local min_width = config.options.forge.min_width
    config.options.forge.min_width = 30
    local buf = review({ thread(3, "Why?") })
    local in_columns = rail_widths(buf, 3)
    config.options.forge.min_width = 0.5
    require("review.forge").redraw(buf)
    local as_ratio = rail_widths(buf, 3)
    local text_width = vim.api.nvim_win_get_width(0)
    config.options.forge.min_width = min_width
    finish()
    -- All but the closing rail.
    assert(in_columns[1] == 29 and in_columns[#in_columns] == 29, vim.inspect(in_columns))
    assert(as_ratio[1] == math.floor(text_width / 2) - 1, vim.inspect({ as_ratio, text_width }))
end

-- Into each thread on its first row, those under a line in order, staying at the last like the hunk jumps.
function T.jumping_steps_into_the_next_and_previous_threads()
    h.repo(h.lines(9), h.edit(h.lines(9), { [3] = "mod 3", [7] = "mod 7" }))
    local buf = review({
        thread(3, "First"),
        thread(3, "Also first", { id = 33 }),
        thread(7, "Second", { id = 7 }),
    })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local review_api, jumped = require("review"), {}
    for _, jump in ipairs({ "next", "next", "next", "next", "prev", "prev", "prev" }) do
        review_api[jump .. "_thread"]()
        local view = require("review.forge.state").open_thread
        table.insert(jumped, { view and view.thread.id, vim.fn.line(".") })
    end
    -- From inside a thread too.
    review_api.next_thread()
    local from_inside = require("review.forge.state").open_thread
    table.insert(jumped, { from_inside and from_inside.thread.id, vim.fn.line(".") })
    finish()
    -- On the first line of the first comment.
    local expected =
        { { 3, 1 }, { 33, 1 }, { 7, 1 }, { 7, 1 }, { 33, 1 }, { 3, 1 }, { 3, 1 }, { 33, 1 } }
    assert(vim.deep_equal(jumped, expected), vim.inspect(jumped))
end

-- Inside a thread, its line is not the cursor's.
function T.replying_from_inside_a_thread_replies_to_it()
    h.repo(h.lines(9), h.edit(h.lines(9), { [3] = "mod 3" }))
    local buf = review({ thread(7, "Elsewhere", { id = 7 }), thread(3, "This", { id = 3 }) })
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    require("review").next_thread()
    require("review").reply()
    local open = require("review.forge.state").open_thread
    local replying = open and { open.thread.id, open.comment }
    vim.cmd.stopinsert()
    finish()
    assert(vim.deep_equal(replying, { 3 }), vim.inspect(replying))
end

-- Like a toggle of relative numbers in the config, which sets them for the current window with :set.
function T.setting_line_numbers_in_a_thread_keeps_its_columns()
    h.repo(h.lines(9), h.edit(h.lines(9), { [3] = "mod 3" }))
    local buf = review({ thread(3, "This", { id = 3 }) })
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    require("review").next_thread()
    local open = assert(require("review.forge.state").open_thread)
    local winid, kept = open.winid, open.window_options.statuscolumn
    local textoff = vim.fn.getwininfo(winid)[1].textoff
    vim.o.relativenumber = true
    vim.o.statuscolumn = "%{v:relnum?v:relnum:v:lnum}  "
    local window = vim.wo[winid]
    local columns =
        { window.relativenumber, window.statuscolumn, vim.fn.getwininfo(winid)[1].textoff }
    vim.o.relativenumber, vim.o.statuscolumn = false, ""
    finish()
    assert(vim.deep_equal(columns, { false, kept, textoff }), vim.inspect({ columns, textoff }))
end

-- From the float, wincmd moves to the window under it, the code, rather than the one beside it.
-- Its column draws the rail and icon over LineNr, which would give them its background.
function T.a_threads_column_has_the_threads_background()
    h.repo(h.lines(9), h.edit(h.lines(9), { [3] = "mod 3" }))
    local buf = review({ thread(3, "This") })
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    require("review").next_thread()
    local mapped = vim.wo.winhighlight:match("LineNr:(%a+)")
    finish()
    assert(mapped == "ReviewThread", vim.inspect(mapped))
end

function T.moving_left_from_a_thread_goes_left_of_the_code()
    h.repo(h.lines(9), h.edit(h.lines(9), { [3] = "mod 3" }))
    local buf = review({ thread(3, "This", { id = 3 }) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local left = vim.api.nvim_win_call(main, function()
        return vim.fn.win_getid(vim.fn.winnr("h"))
    end)
    require("review").next_thread()
    vim.cmd("normal " .. vim.keycode("<C-w>h"))
    local landed, open = vim.api.nvim_get_current_win(), require("review.forge.state").open_thread
    finish()
    assert(left ~= main and landed == left and not open, vim.inspect({ left, main, landed }))
end

-- Like :edit, Ctrl-o or gf, which would show the file in the thread's window.
function T.opening_a_file_from_a_thread_opens_it_in_the_codes_window()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.write("other.txt", h.lines(5))
    local buf = review({ thread(3, "This") })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    require("review").next_thread()
    local float = vim.api.nvim_get_current_win()
    vim.cmd("edit +4 other.txt")
    local landed, line = vim.api.nvim_get_current_win(), vim.fn.line(".")
    local name = vim.fn.expand("%:t")
    local open = require("review.forge.state").open_thread
    local float_gone = not vim.api.nvim_win_is_valid(float)
    finish()
    assert(
        landed == main and name == "other.txt" and line == 4,
        vim.inspect({ landed, main, name, line })
    )
    assert(float_gone and not open, vim.inspect({ float_gone, open }))
end

-- From line 1 to a thread off screen, which the code scrolls to.
function T.jumping_to_a_thread_off_screen_shows_it()
    h.repo(h.lines(200), h.edit(h.lines(200), { [150] = "mod 150" }))
    local buf = review({ thread(150, "Far") })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    require("review").next_thread()
    local view = require("review.forge.state").open_thread
    local hidden = view and vim.api.nvim_win_get_config(view.winid).hide
    finish()
    assert(view and not hidden, vim.inspect({ view ~= nil, hidden }))
end

-- By cells, so words of wide characters, which take two each, too.
function T.long_comments_wrap_at_the_max_width_keeping_lines_that_fit()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local long = vim.trim(("word "):rep(40))
    local buf = review({
        thread(3, "    indented code\n" .. long, { id = 1 }),
        thread(5, ("漢"):rep(100), { id = 2 }),
    })
    local shown = marked(buf)
    local widths, wide = rail_widths(buf, 3), rail_widths(buf, 5)
    finish()
    assert(shown[3][2] == "indented code", vim.inspect(shown))
    assert(#shown[3] > 3, vim.inspect(shown))
    for _, width in ipairs(widths) do
        assert(
            width == widths[1] and width <= config.options.forge.max_width - 1 and width > 60,
            vim.inspect(widths)
        )
    end
    for _, width in ipairs(wide) do
        assert(width == wide[1] and width <= config.options.forge.max_width - 1, vim.inspect(wide))
    end
end

-- Rows wrap where the section's window wraps them, like after - and / in a URL, so stepping in shifts nothing.
function T.comments_wrap_like_the_window_that_edits_them()
    local lines = {
        "🟠 **medium - style**",
        "The example parser reads `input_file` (line 12) twice in a row. "
            .. "This change copies it into the new `output_file` writer (line 30). "
            .. "Anyone reading the code can follow it.",
        "*Posted by [Example Bot]"
            .. "(https://example.com/some-group/sub-project/review-tool) "
            .. "a1b2c3d4 using model-name-1-2 at e5f6a7b8*",
        "    indented, then a long tail of words that has to wrap somewhere along the way, "
            .. "at some point",
        ("a-b/c.d e,f;g:h?i!j@k*l+m n--o//p..q "):rep(3),
        "漢字 " .. ("漢"):rep(30) .. " end, with words after the wide ones",
    }
    local layout = require("review.ui.threads.layout")
    -- Wider than any thread, as a float is cut to the editor.
    vim.o.columns = 200
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    local win = vim.api.nvim_open_win(buf, false, {
        relative = "editor",
        row = 0,
        col = 0,
        width = 10,
        height = 10,
        style = "minimal",
    })
    local options = { wrap = true, linebreak = true, showbreak = "NONE", breakindent = false }
    for name, value in pairs(options) do
        vim.wo[win][name] = value
    end
    local mismatches = {}
    for window_width = 30, 100, 7 do
        local thread = { id = 1, comments = { { author = "r", body = table.concat(lines, "\n") } } }
        local rows, _, texts = layout.rail(thread, { window_width = window_width })
        local text = texts[1]
        vim.api.nvim_win_resize(win, text.width, -1)
        local expected = {}
        for lnum, line in ipairs(lines) do
            local by_row, last = {}, -1
            for col, char in line:gmatch("()([%z\1-\127\194-\244][\128-\191]*)") do
                local vcol = vim.fn.virtcol({ lnum, col }, true, win)[1]
                local row = math.floor((vcol - 1) / text.width)
                by_row[row] = (by_row[row] or "") .. char
                last = math.max(last, row)
            end
            for row = 0, last do
                table.insert(expected, vim.trim(by_row[row] or ""))
            end
        end
        local actual = {}
        for row = text.row, text.row + text.rows - 1 do
            local joined = table.concat(vim.tbl_map(function(chunk)
                return chunk[1]
            end, rows[row]))
            local rail = config.options.forge.rail
            table.insert(actual, vim.trim((joined:gsub(rail.left, ""):gsub(rail.right, ""))))
        end
        if not vim.deep_equal(actual, expected) then
            table.insert(mismatches, { width = text.width, actual = actual, expected = expected })
        end
    end
    vim.api.nvim_win_close(win, true)
    assert(#mismatches == 0, vim.inspect(mismatches[1]))
end

-- A word split at exactly the width, and a header wider than the room cut, as the rows are as wide as the window.
function T.threads_fit_a_narrow_window()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local base = vim.trim(h.git("rev-parse", "dev"))
    local author = { author = ("a"):rep(60), body = "Long name" }
    local buf = review({
        thread(3, ("x"):rep(200), { id = 1 }),
        thread(5, "Old", { id = 2, commit = base, resolved = true, comments = { author } }),
    })
    vim.cmd("vertical resize 30")
    -- Headless Neovim has no screen to fire it.
    vim.api.nvim_exec_autocmds("WinResized", { group = "review_forge" })
    local widths = vim.list_extend(rail_widths(buf, 3), rail_widths(buf, 5))
    -- All but the closing rail.
    local room = vim.api.nvim_win_get_width(0)
        - vim.fn.strdisplaywidth(config.options.forge.rail.right)
    finish()
    for _, width in ipairs(widths) do
        assert(width == room, vim.inspect({ widths, room }))
    end
end

-- Measured without the current window, which pushes a wide character at its edge to the next row.
function T.wide_characters_keep_the_rail_straight_whatever_window_is_current()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, ("x"):rep(41) .. ("漢"):rep(30)) })
    vim.cmd("topleft 20vnew")
    require("review.ui.threads.marks").mark(buf)
    local widths = vim.tbl_map(function(chunks)
        return vim.api.nvim_strwidth(rail_row(chunks))
    end, thread_rows(buf, 3))
    vim.cmd.close()
    finish()
    for _, width in ipairs(widths) do
        assert(width == widths[1], vim.inspect(widths))
    end
end

-- Comments and drafts render markdown in their virtual lines, wrapped lines and code blocks too, not only when focused.
function T.comments_render_markdown_when_not_focused()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local wrapped_bold = string.rep("word ", 20) .. "**bold across wrap**"
    local body = table.concat({
        "# Title",
        "Some **bold** and `code`",
        "```lua",
        "local x = 1",
        "```",
        wrapped_bold,
    }, "\n")
    local buf = review({ thread(3, body) })
    local rows = thread_rows(buf, 3)
    local function groups_for(row, needle)
        for _, chunk in ipairs(row) do
            if chunk[1]:find(needle, 1, true) then
                return type(chunk[2]) == "table" and chunk[2] or { chunk[2] }
            end
        end
        return {}
    end
    local heading = groups_for(rows[2], "# Title")
    local bold = groups_for(rows[3], "**bold**")
    local code = groups_for(rows[3], "`code`")
    local keyword = groups_for(rows[5], "local")
    local fence = groups_for(rows[6], "```")
    local wrap_cont = groups_for(rows[8], "wrap**")
    finish()
    assert(
        vim.tbl_contains(heading, "ReviewThreadText")
            and vim.tbl_contains(heading, "@markup.heading.1.markdown"),
        vim.inspect(heading)
    )
    assert(
        vim.tbl_contains(bold, "ReviewThreadText")
            and vim.tbl_contains(bold, "@markup.strong.markdown_inline"),
        vim.inspect({ rows[3], bold })
    )
    assert(
        vim.tbl_contains(code, "ReviewThreadText")
            and vim.tbl_contains(code, "@markup.raw.markdown_inline"),
        vim.inspect({ rows[3], code })
    )
    assert(
        vim.tbl_contains(keyword, "ReviewThreadText") and vim.tbl_contains(keyword, "@keyword.lua"),
        vim.inspect({ rows[5], keyword })
    )
    assert(
        vim.tbl_contains(fence, "@markup.raw.block.markdown")
            and not vim.tbl_contains(fence, "@variable.lua"),
        vim.inspect({ rows[6], fence })
    )
    assert(
        vim.tbl_contains(wrap_cont, "ReviewThreadText")
            and vim.tbl_contains(wrap_cont, "@markup.strong.markdown_inline"),
        vim.inspect({ rows[7], rows[8], wrap_cont })
    )
end

-- Groups linking to Normal, like a code block's, go on the thread's background, as in its window's 'winhighlight'.
function T.code_blocks_keep_the_threads_background_out_of_its_window()
    vim.api.nvim_set_hl(0, "DiagnosticVirtualLinesInfo", { fg = "#0000ff", bg = "#111111" })
    vim.api.nvim_set_hl(0, "Normal", { fg = "#ffffff", bg = "#222222" })
    vim.api.nvim_set_hl(0, "@markup.raw.block.markdown", { link = "Normal" })
    config.set_highlights()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "```lua\nlocal x = 1\n```") })
    local backgrounds = {}
    for _, chunk in ipairs(thread_rows(buf, 3)[3]) do
        if chunk[1]:find("local", 1, true) then
            local bg
            for _, group in ipairs(type(chunk[2]) == "table" and chunk[2] or { chunk[2] }) do
                bg = vim.api.nvim_get_hl(0, { name = group, link = false }).bg or bg
            end
            table.insert(backgrounds, bg or "none")
        end
    end
    finish()
    vim.cmd("hi clear DiagnosticVirtualLinesInfo | hi clear Normal")
    vim.api.nvim_set_hl(0, "@markup.raw.block.markdown", {})
    config.set_highlights()
    assert(vim.deep_equal(backgrounds, { 0x111111 }), vim.inspect(backgrounds))
end

-- The thread icon is in the names' colour.
function T.author_names_are_bold_in_open_and_resolved_threads()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Open"), thread(5, "Done", { id = 5, resolved = true }) })
    local function header_groups(line)
        local name_group, icon_group
        for _, chunk in
            ipairs(vim.list_extend(vim.list_slice(top_row(buf, line)), thread_rows(buf, line)[1]))
        do
            if chunk[1] == "reviewer" then
                name_group = chunk[2]
            elseif chunk[1] == config.options.forge.thread_icon then
                icon_group = chunk[2]
            end
        end
        return name_group, icon_group
    end
    local open_group, icon_group = header_groups(3)
    local resolved_group = header_groups(5)
    finish()
    for _, group in ipairs({ open_group, resolved_group }) do
        assert(
            group and vim.api.nvim_get_hl(0, { name = group, link = false }).bold,
            vim.inspect({ open_group, resolved_group })
        )
    end
    assert(icon_group == open_group, vim.inspect({ icon_group, open_group }))
end

-- Each state's icon in its own colour, a pending one by any comment in our pending review, and one started here.
function T.thread_icons_are_coloured_by_state()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local base = vim.trim(h.git("rev-parse", "dev"))
    local pending = thread(6, "Mine", { id = 6 })
    pending.comments[1].draft = true
    local buf = review({
        thread(1, "Open", { id = 1 }),
        thread(5, "Done", { id = 5, resolved = true }),
        pending,
        thread(3, "Old", { id = 3, commit = base }),
    })
    vim.api.nvim_win_set_cursor(0, { 8, 0 })
    require("review").comment()
    vim.cmd.stopinsert()
    vim.cmd.wincmd("p")
    local options, icons = config.options.forge, {}
    for _, line in ipairs({ 1, 5, 6, 3, 8 }) do
        local chunks = top_row(buf, line)
        for _, chunk in ipairs(chunks) do
            local group = top_group(chunk[2])
            if
                vim.tbl_contains({
                    options.thread_icon,
                    options.resolved_icon,
                    options.pending_icon,
                    options.outdated_icon,
                    options.local_icon,
                }, chunk[1])
            then
                local hl = vim.api.nvim_get_hl(0, { name = group, link = false })
                table.insert(icons, { chunk[1], hl.fg })
                break
            end
        end
    end
    finish()
    local function fg(name)
        return vim.api.nvim_get_hl(0, { name = name, link = false }).fg
    end
    assert(
        vim.deep_equal(icons, {
            { options.thread_icon, fg("ReviewThreadAuthor") },
            { options.resolved_icon, fg("DiagnosticOk") },
            { options.pending_icon, fg("Statement") },
            { options.outdated_icon, fg("DiagnosticWarn") },
            { options.local_icon, fg("DiagnosticWarn") },
        }),
        vim.inspect(icons)
    )
end

-- In review mode it goes to our pending review, so it is in the pending colour.
function T.a_new_thread_in_review_mode_is_in_the_pending_colour()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    config.options.forge.comment_mode = "review"
    local buf = review({})
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    require("review").comment()
    vim.cmd.stopinsert()
    vim.cmd.wincmd("p")
    local group
    for _, chunk in ipairs(top_row(buf, 3)) do
        if chunk[1] == config.options.forge.local_icon then
            group = top_group(chunk[2])
        end
    end
    config.options.forge.comment_mode = "direct"
    finish()
    assert(group == "ReviewThreadPendingIcon", vim.inspect(group))
end

-- Only the icon tells them apart.
function T.resolved_threads_look_like_open_ones_but_their_icon()
    local function groups(resolved)
        h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
        config.options.forge.border = { top = "━", bottom = "━" }
        local buf = review({ thread(3, "Done", { resolved = resolved }) })
        local virt_lines = h.marks(buf, "review_threads", 3, 3)[1][4].virt_lines
        local window = vim.fn.win_findbuf(buf)[1]
        vim.api.nvim_set_current_win(window)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        require("review").next_thread()
        local winhighlight = vim.wo.winhighlight
        finish()
        local top = table.remove(virt_lines, 2)
        -- Without the buttons, whose Resolve reads Unresolve.
        virt_lines = vim.tbl_filter(function(row)
            return not vim.iter(row):any(function(chunk)
                return chunk[2] == "ReviewThreadButton"
            end)
        end, virt_lines)
        local icon = vim.iter(top):find(function(chunk)
            return chunk[1] == config.options.forge.resolved_icon
        end)
        return virt_lines, winhighlight, icon and top_group(icon[2])
    end
    local open, open_window = groups(false)
    local resolved, resolved_window, icon = groups(true)
    assert(vim.deep_equal(open, resolved), vim.inspect({ open, resolved }))
    assert(open_window == resolved_window, vim.inspect({ open_window, resolved_window }))
    assert(icon == "ReviewThreadResolvedIcon", vim.inspect(icon))
end

-- Hidden too, and from inside a thread, its own rather than the cursor line's.
function T.a_thread_opens_in_a_float_with_its_comments()
    h.repo(h.lines(9), h.edit(h.lines(9), { [3] = "mod 3" }))
    local replied = thread(3, "Why?")
    table.insert(replied.comments, { author = "you", body = "Because\nreasons" })
    local buf = review({ replied })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    require("review").thread()
    local float = vim.api.nvim_win_get_config(0)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    h.press("q")
    local closed = vim.api.nvim_win_get_config(0).relative == ""
    require("review").toggle_threads()
    require("review").thread()
    local hidden = vim.api.nvim_win_get_config(0).relative ~= ""
        and vim.api.nvim_buf_get_lines(0, 0, -1, false)
    if hidden then
        h.press("q")
    end
    require("review").toggle_threads()
    vim.api.nvim_set_current_win(main)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    require("review").next_thread()
    require("review").thread()
    local inside, filetype =
        table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"), vim.bo.filetype
    vim.cmd.close()
    finish()
    assert(float.relative ~= "", "not a float")
    assert(
        vim.deep_equal(lines, { "reviewer", "Why?", "", "you", "Because", "reasons" }),
        vim.inspect(lines)
    )
    assert(closed, "q did not close it")
    assert(vim.deep_equal(hidden, lines), vim.inspect(hidden))
    assert(filetype == "markdown" and inside:find("Why?", 1, true), filetype .. ": " .. inside)
end

function T.lines_without_a_thread_say_so()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    local warned, notify = nil, vim.notify
    vim.notify = function(message)
        warned = message
    end
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    require("review").thread()
    vim.notify = notify
    finish()
    assert(warned == "No thread on this line", warned)
end

-- Warned once on starting, not again on each load that finds none, and again when listing threads.
function T.a_branch_without_a_pull_request_says_so()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    store({})
    config.options.forge.enabled = true
    local messages = notified(function()
        h.review("file.txt")
        wait_for_threads()
        require("review.forge").load()
        vim.wait(100)
    end)
    local listing = notified(function()
        require("review").threads()
    end)
    finish()
    local warnings = vim.tbl_filter(function(message)
        return message.message == "No pull request from branch into dev"
    end, messages)
    assert(#warnings == 1 and warnings[1].level == vim.log.levels.WARN, vim.inspect(messages))
    assert(listing[1].message == "No pull request from branch into dev", vim.inspect(listing))
end

-- Pull requests are between branches, so against a commit, HEAD, or from a detached HEAD, none is looked for,
-- saying so once.
function T.threads_are_only_looked_for_between_branches()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    store({
        { id = 1, branch = "branch", threads = { thread(3, "Hi") } },
        { id = 2, branch = "HEAD", threads = {} },
    })
    config.options.forge.enabled = true
    local found = {}
    local function check(base)
        local messages = notified(function()
            require("review").stop()
            require("review").start(base)
            wait_for_threads()
        end)
        local said = #messages == 1 and messages[1].level == vim.log.levels.INFO
        table.insert(found, { base, #forge().threads, said })
    end
    check(vim.trim(h.git("rev-parse", "dev")))
    check("HEAD")
    check("@")
    h.git("checkout", "-q", "--detach")
    check("dev")
    finish()
    for _, result in ipairs(found) do
        assert(result[2] == 0 and result[3], vim.inspect(found))
    end
end

-- Of the pull request from the branch into the review's base, not another from the branch.
function T.threads_are_of_the_pull_request_into_the_base()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    store({
        { id = 1, branch = "branch", base = "other", threads = { thread(3, "Into other") } },
        { id = 2, branch = "branch", base = "dev", threads = { thread(3, "Into dev") } },
    })
    config.options.forge.enabled = true
    local main = h.review("file.txt")
    wait_for_threads()
    local shown = marked(vim.api.nvim_win_get_buf(main))[3]
    finish()
    assert(vim.tbl_contains(shown or {}, "Into dev"), vim.inspect(shown))
end

-- Only as shown: who wrote a comment stays, to tell ours.
function T.comments_show_the_author_name_the_option_gives()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    config.options.forge.author_name = function(author)
        return author:upper()
    end
    local buf = review({ thread(3, "Finding", { id = 1 }) })
    local shown = marked(buf)[3]
    config.options.forge.author_name = nil
    finish()
    assert(vim.deep_equal(shown, { "REVIEWER", "Finding" }), vim.inspect(shown))
end

-- Others' comments drop what is after their last ---, like a bot's footer, and HTML comments, a line of them too,
-- each of which can be turned off. Ours keep them to edit.
function T.comments_drop_footers_and_html_comments_unless_turned_off()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local footer = "Finding\n\n---\nNot this\n\n---\n*Posted by a bot*\n<!-- key -->"
    local commented = thread(3, footer, { id = 1 })
    table.insert(commented.comments, { author = "test", body = "Mine\n---\nkept" })
    local body = "Finding <!-- id: 1 -->here\n<!-- debug\nid: 2 -->\nAfter\n---\nFooter"
    local buf = review({ commented, thread(5, body, { id = 2 }) })
    local shown = marked(buf)
    config.options.forge.hide_html_comments = false
    config.options.forge.hide_footers = false
    require("review.forge").load()
    vim.wait(1000, function()
        return #(marked(buf)[5] or {}) > #shown[5]
    end)
    local whole = marked(buf)[5]
    config.options.forge.hide_html_comments = true
    config.options.forge.hide_footers = true
    finish()
    assert(
        vim.deep_equal(
            shown[3],
            { "reviewer", "Finding", "---", "Not this", "test", "Mine", "---", "kept" }
        ),
        vim.inspect(shown[3])
    )
    assert(vim.deep_equal(shown[5], { "reviewer", "Finding here", "After" }), vim.inspect(shown[5]))
    assert(whole[#whole] == "Footer" and whole[3] == "<!-- debug", vim.inspect(whole))
end

-- Like GitHub gives comments written in its web page, ours too.
function T.comments_with_carriage_returns_show_without_them()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local commented = thread(3, "First\r\nsecond")
    table.insert(commented.comments, { author = "test", body = "Mine\r\nhere" })
    local buf = review({ commented })
    local shown = marked(buf)[3]
    finish()
    assert(
        vim.deep_equal(shown, { "reviewer", "First", "second", "test", "Mine", "here" }),
        vim.inspect(shown)
    )
end

-- Says which pull request it found and is loading, once, not again on each load of the same one.
function T.finding_a_pull_request_says_it_is_loading_it()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local messages = notified(function()
        review({ thread(3, "Why?") })
        require("review.forge").load()
        wait_for_threads()
        vim.wait(100)
    end)
    finish()
    local texts = vim.tbl_map(function(message)
        return message.message
    end, messages)
    assert(
        vim.deep_equal(texts, {
            "Finding branch → dev",
            "Loading pull request 1",
            "Loaded pull request 1",
        }),
        vim.inspect(messages)
    )
end

-- With Neovim's own vim.notify, finding one spins until its threads load, then says they did.
function T.loading_threads_spins_on_one_message_with_neovims_notify()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    local integration, reply = assert(forge().integration), nil
    integration.threads = function(_, _, _, callback, on_found)
        on_found("pull request 2")
        reply = callback
    end
    local echoed, echo, notify = {}, vim.api.nvim_echo, vim.notify
    vim.notify = _G.builtin_notify
    vim.api.nvim_echo = function(chunks, history, opts)
        -- Without the empty one ending the progress message before the result.
        if opts.id == "review.progress" and chunks[1][1] ~= "" then
            table.insert(echoed, { text = chunks[1][1], history = history })
        end
    end
    local ok, err = pcall(function()
        require("review.forge").load()
        vim.wait(500, function()
            return #echoed > 2
        end)
        assert(reply)({ thread(3, "Why?") })
    end)
    local spun = #echoed
    vim.wait(200)
    vim.api.nvim_echo, vim.notify = echo, notify
    finish()
    assert(ok, err)
    assert(spun > 3 and #echoed == spun, vim.inspect(echoed))
    for i = 1, spun - 1 do
        assert(echoed[i].text:match("^.- Loading pull request 2$"), vim.inspect(echoed))
    end
    assert(
        vim.deep_equal(echoed[spun], { text = "\u{f0e1e} Loaded pull request 2", history = true }),
        vim.inspect(echoed[spun])
    )
end

-- Only in review mode, as direct comments have no review to submit, then as the event and loading what it made public.
function T.submitting_sends_the_pending_review_in_review_mode()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    local integration, submitted, loads = assert(forge().integration), {}, 0
    integration.submit = function(_, event, body, callback)
        table.insert(submitted, { event, body })
        callback(true)
    end
    local threads = integration.threads
    integration.threads = function(...)
        loads = loads + 1
        threads(...)
    end
    local messages = notified(function()
        require("review").submit("approve", "LGTM")
        config.options.forge.comment_mode = "review"
        require("review").submit("merge")
        require("review").submit("approve", "LGTM")
        require("review").submit()
        vim.wait(1000, function()
            return loads == 2
        end)
    end)
    config.options.forge.comment_mode = "direct"
    finish()
    assert(
        vim.deep_equal(submitted, { { "APPROVE", "LGTM" }, { "COMMENT", "" } }),
        vim.inspect(submitted)
    )
    assert(loads == 2, loads)
    local texts = vim.tbl_map(function(message)
        return message.message
    end, messages)
    assert(
        vim.deep_equal(texts, {
            'Needs comment_mode = "review"',
            "Unknown event: merge",
            "Submitting approve",
            "Submitted approve",
            "Submitting comment",
            "Submitted comment",
        }),
        vim.inspect(texts)
    )
end

-- With Neovim's own vim.notify, one message spins until the forge replies, then says how it went.
function T.submitting_spins_on_one_message_with_neovims_notify()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    local integration, reply = assert(forge().integration), nil
    integration.submit = function(_, _, _, callback)
        reply = callback
    end
    local echoed, echo, notify = {}, vim.api.nvim_echo, vim.notify
    vim.notify = _G.builtin_notify
    vim.api.nvim_echo = function(chunks, history, opts)
        -- Without the empty one ending the progress message before the result.
        if opts.id == "review.progress" and chunks[1][1] ~= "" then
            table.insert(echoed, { text = chunks[1][1], history = history })
        end
    end
    config.options.forge.comment_mode = "review"
    local ok, err = pcall(function()
        require("review").submit()
        vim.wait(500, function()
            return #echoed > 2
        end)
        assert(reply)(true)
    end)
    local spun = #echoed
    vim.wait(400)
    vim.api.nvim_echo, vim.notify = echo, notify
    config.options.forge.comment_mode = "direct"
    finish()
    assert(ok, err)
    assert(spun > 3 and #echoed == spun, vim.inspect(echoed))
    for i = 1, spun - 1 do
        assert(echoed[i].text:match("^.- Submitting comment$"), vim.inspect(echoed))
    end
    assert(
        vim.deep_equal(echoed[spun], { text = "\u{f0e1e} Submitted comment", history = true }),
        vim.inspect(echoed[spun])
    )
end

-- Says it started before the forge replies, and why it failed.
function T.submitting_says_when_it_starts_and_fails()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    local integration, reply = assert(forge().integration), nil
    integration.submit = function(_, _, _, callback)
        reply = callback
    end
    config.options.forge.comment_mode = "review"
    local started = notified(function()
        require("review").submit("request_changes")
    end)
    local failed = notified(function()
        assert(reply)(nil, "Forbidden")
    end)
    config.options.forge.comment_mode = "direct"
    finish()
    assert(
        #started == 1
            and started[1].message == "Submitting request_changes"
            and started[1].level == vim.log.levels.INFO,
        vim.inspect(started)
    )
    assert(#failed == 1 and failed[1].message:find("Forbidden", 1, true), vim.inspect(failed))
end

-- Given as a class, like one of the config's own.
function T.an_integration_can_be_given_as_a_class()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local Given = require("review.forge.integrations").extend()
    function Given.new(options)
        return setmetatable({ options = options }, Given)
    end
    function Given:threads(_, _, callback)
        callback({ thread(3, "Given") })
    end
    config.options.forge.enabled, config.options.forge.integration = true, Given
    local main = h.review("file.txt")
    wait_for_threads()
    local shown = marked(vim.api.nvim_win_get_buf(main))
    config.options.forge.integration = "mock"
    finish()
    assert(vim.deep_equal(shown[3], { "reviewer", "Given" }), vim.inspect(shown))
end

function T.an_unreadable_mock_file_warns()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local git_dir = vim.trim(h.git("rev-parse", "--absolute-git-dir"))
    local messages = notified(function()
        vim.fn.mkdir(git_dir .. "/review", "p")
        vim.fn.writefile({ "{ not json" }, git_dir .. "/review/mock-forge.json")
        config.options.forge.enabled = true
        h.review("file.txt")
        wait_for_threads()
    end)
    finish()
    -- After checking, then that there is no pull request, as it reads none.
    messages = vim.tbl_filter(function(message)
        return message.level == vim.log.levels.WARN
    end, messages)
    assert(
        messages[1].level == vim.log.levels.WARN
            and messages[1].message:find("mock-forge.json", 1, true),
        vim.inspect(messages)
    )
end

-- On refresh, and every refresh interval, so new comments on the forge show without one.
function T.threads_load_again_on_refresh()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local shown = {}
    for _, interval in ipairs({ 60, 0.2 }) do
        config.options.forge.refresh_interval = interval
        local buf = review({ thread(3, "First") })
        store({
            {
                id = 1,
                branch = "branch",
                threads = { thread(3, "First"), thread(5, "Second", { id = 5 }) },
            },
        })
        if interval == 60 then
            require("review").refresh():wait()
        end
        vim.wait(2000, function()
            return #forge().threads == 2
        end)
        local lines = vim.tbl_keys(marked(buf))
        table.sort(lines)
        table.insert(shown, lines)
        finish()
    end
    config.options.forge.refresh_interval = 60
    assert(vim.deep_equal(shown, { { 3, 5 }, { 3, 5 } }), vim.inspect(shown))
end

-- At once on switching branch, not once the new branch's threads are back, as they are another branch's.
function T.switching_branch_closes_the_threads_at_once()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Old") }, 300)
    local shown = vim.tbl_count(marked(buf))
    h.git("checkout", "-q", "-b", "other")
    require("review").refresh():wait()
    local after = { vim.tbl_count(marked(buf)), #forge().threads }
    finish()
    assert(shown == 1 and vim.deep_equal(after, { 0, 0 }), vim.inspect({ shown, after }))
end

-- The old branch's progress ends at once, and its load coming back after says nothing over the new one's.
function T.switching_branch_ends_the_old_progress_for_the_new()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    forge().reset()
    local integration, replies = assert(forge().integration), {}
    integration.threads = function(_, branch, _, callback, on_found)
        on_found("pull request of " .. branch)
        replies[branch] = callback
    end
    local echoed, echo, notify = {}, vim.api.nvim_echo, vim.notify
    vim.notify = _G.builtin_notify
    vim.api.nvim_echo = function(chunks, history, opts)
        if opts.id == "review.progress" then
            table.insert(echoed, { text = chunks[1][1], history = history })
        end
    end
    local ok, err = pcall(function()
        forge().load()
        h.git("checkout", "-q", "-b", "other")
        require("review").refresh():wait()
        assert(replies.branch and replies.other)
        local switched = #echoed
        replies.branch({ thread(3, "Old") })
        vim.wait(200)
        local stale = vim.list_slice(echoed, switched + 1)
        replies.other({})
        vim.wait(50)
        return stale
    end)
    vim.api.nvim_echo, vim.notify = echo, notify
    finish()
    assert(ok, err)
    for _, echo in ipairs(err) do
        assert(echo.text:find("pull request of other", 1, true), vim.inspect(echoed))
    end
    local cleared = vim.iter(echoed):any(function(echo)
        return echo.text == ""
    end)
    assert(cleared, vim.inspect(echoed))
    assert(
        vim.deep_equal(
            echoed[#echoed],
            { text = "\u{f0e1e} Loaded pull request of other", history = true }
        ),
        vim.inspect(echoed)
    )
end

-- Until the last load is back, as a forge's process can take longer than the interval, then loads once more for
-- what changed meanwhile, like a reply posted.
function T.a_load_waits_for_the_last_one()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "First") })
    local integration_threads = require("review.forge.integrations.mock").threads
    local calls = 0
    require("review.forge.integrations.mock").threads = function(self, branch, base, callback)
        calls = calls + 1
        vim.defer_fn(function()
            integration_threads(self, branch, base, callback)
        end, 200)
    end
    forge().load()
    store({
        {
            id = 1,
            branch = "branch",
            threads = { thread(3, "First"), thread(5, "Second", { id = 5 }) },
        },
    })
    forge().load()
    forge().load()
    vim.wait(800)
    require("review.forge.integrations.mock").threads = integration_threads
    local loaded = #forge().threads
    finish()
    assert(calls == 2 and loaded == 2, vim.inspect({ calls, loaded }))
end

function T.files_opened_later_show_their_threads()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.commit({ ["other.txt"] = h.lines(3) })
    review({ thread(2, "Other", { path = "other.txt" }) })
    vim.cmd.edit("other.txt")
    local shown = vim.tbl_keys(marked(vim.api.nvim_get_current_buf()))
    finish()
    assert(vim.deep_equal(shown, { 2 }), vim.inspect(shown))
end

-- Deleted in the review, its threads show on its old lines in the panel's view of it.
function T.a_deleted_file_shows_its_threads()
    h.repo(h.lines(5), h.lines(5))
    local commit = head()
    h.commit({ ["other.txt"] = { "a" } })
    h.git("rm", "-q", "file.txt")
    h.git("commit", "-qm", "delete")
    local edited, panel = review({ thread(3, "Old", { commit = commit }) })
    local main = vim.fn.win_findbuf(edited)[1]
    vim.api.nvim_win_call(main, vim.cmd.enew)
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(panel)[1])
    h.pick("file.txt")
    local buf = vim.api.nvim_win_get_buf(main)
    local shown, name = marked(buf), vim.api.nvim_buf_get_name(buf)
    finish()
    assert(vim.deep_equal(shown, { [3] = { "reviewer", "Old" } }), vim.inspect({ shown, name }))
end

-- Added and deleted on the branch, so not in the review: opened and listed as it was at the thread's commit.
function T.a_thread_on_a_file_gone_from_the_branch_opens_on_its_line()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.commit({ ["gone.txt"] = h.lines(4) })
    local gone_thread = thread(2, "Gone", { path = "gone.txt" })
    h.git("rm", "-q", "gone.txt")
    h.git("commit", "-qm", "delete")
    review({ gone_thread })
    local found = vim.iter(forge().located()):find(function(found)
        return found.thread.path == "gone.txt"
    end)
    local main = vim.api.nvim_get_current_win()
    forge().open(found)
    local buf = vim.api.nvim_win_get_buf(main)
    local lines, line, modifiable =
        vim.api.nvim_buf_get_lines(buf, 0, -1, false), found.line, vim.bo[buf].modifiable
    local shown = marked(buf)
    require("review").threads()
    local listed = vim.iter(vim.fn.getqflist())
        :map(function(item)
            return vim.api.nvim_buf_get_name(item.bufnr) .. ":" .. item.lnum
        end)
        :totable()
    vim.cmd.cclose()
    finish()
    assert(vim.tbl_contains(listed, "review://gone.txt:2"), vim.inspect(listed))
    assert(vim.deep_equal(lines, h.lines(4)) and not modifiable, vim.inspect({ lines, modifiable }))
    assert(
        line == 2 and vim.deep_equal(shown, { [2] = { "reviewer", "Gone" } }),
        vim.inspect({ line, shown })
    )
end

function T.an_error_stops_threads_but_not_the_review()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local threads, notify, errored = Mock.threads, vim.notify, nil
    Mock.threads = function()
        error("broken")
    end
    vim.notify = function(message, level)
        errored = level == vim.log.levels.ERROR and message or errored
    end
    local ok, err = pcall(review, {})
    vim.wait(1000, function()
        return errored ~= nil
    end)
    Mock.threads, vim.notify = threads, notify
    local reviewing, threads_on = require("review").active(), forge().active()
    finish()
    assert(ok, err)
    assert(errored and errored:find("broken", 1, true), errored)
    assert(reviewing and not threads_on, vim.inspect({ reviewing, threads_on }))
end

-- Replies

-- The rows of the rail under the line, without the rail.
-- The reply of the first thread under the line: our name, then its draft or placeholder.
local function reply_rows(buf, line)
    local rail = require("review.ui.threads.marks").rails_on(buf, line)[1]
    local virt_lines = h.marks(buf, "review_threads", line, line)[1][4].virt_lines
    return vim.tbl_map(
        row_text,
        vim.list_slice(virt_lines, rail.prompt.header_row, rail.first_row + rail.rows - 2)
    )
end

local function rows_under(buf, line)
    return vim.tbl_map(row_text, thread_rows(buf, line))
end

local function stored_comments()
    local git_dir = vim.trim(h.git("rev-parse", "--absolute-git-dir"))
    return Mock.read(git_dir .. "/review/mock-forge.json").requests[1].threads[1].comments
end

-- Opens the reply on the thread at the line and types the text into it.
local function reply(line, text)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    require("review").reply()
    vim.cmd.stopinsert()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, "\n"))
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
end

-- Starts a thread on the cursor line and types the text into its prompt.
local function comment(line, text)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    require("review").comment()
    vim.cmd.stopinsert()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, "\n"))
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
end

local function stored_threads()
    local git_dir = vim.trim(h.git("rev-parse", "--absolute-git-dir"))
    return Mock.read(git_dir .. "/review/mock-forge.json").requests[1].threads
end

-- On the line at HEAD, as forges place threads at a commit, past the lines changed locally above it.
function T.commenting_on_a_line_starts_a_thread_there()
    h.repo(
        h.lines(8),
        h.edit(h.lines(8), { [3] = "mod 3" }),
        h.edit(h.lines(8), { [3] = "mod 3", [1] = false })
    )
    local buf = review({ thread(8, "Other", { id = 8 }) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    comment(4, "Looks off")
    local writing = vim.api.nvim_get_current_win() ~= main
    h.input("<CR>")
    vim.wait(1000, function()
        return #stored_threads() == 2 and vim.tbl_contains(marked(buf)[4] or {}, "Looks off")
    end)
    local threads, shown = stored_threads(), marked(buf)[4]
    -- One thread, the started one, which the session moved to.
    local threads_shown = #require("review.ui.threads.marks").rails_on(buf, 4)
    local view = require("review.forge.state").open_thread
    finish()
    assert(writing, "no prompt opened")
    assert(threads_shown == 1, threads_shown)
    assert(view and view.thread.id == threads[2].id, vim.inspect(view and view.thread))
    local started = threads[2]
    assert(
        started
            and started.path == "file.txt"
            and started.line == 5
            and started.commit == head()
            and started.comments[1].body == "Looks off",
        vim.inspect(threads)
    )
    assert(vim.tbl_contains(shown or {}, "Looks off"), vim.inspect(shown))
end

-- Enter again while it sends, from the thread, sends nothing more.
function T.enter_while_a_comment_sends_starts_one_thread()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) }, 200)
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    comment(4, "Looks off")
    h.input("<CR>")
    h.input("<CR>")
    vim.wait(1000, function()
        return vim.tbl_contains(marked(buf)[4] or {}, "Looks off")
    end)
    vim.wait(400)
    local threads = stored_threads()
    finish()
    assert(#threads == 2, vim.inspect(threads))
end

-- Read-only while sending, as what is typed then would be lost or sent half. Writable again once sent.
function T.a_reply_is_read_only_while_it_sends()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") }, 300)
    reply(3, "Sent")
    local section = vim.api.nvim_get_current_buf()
    h.input("<CR>")
    local sending = vim.bo[section].modifiable
    h.input("Atyped<Esc>")
    local typed = vim.api.nvim_buf_get_lines(section, 0, -1, false)
    vim.wait(2000, function()
        return #stored_comments() == 2
            and not require("review.forge.state").drafts:sending_in({ id = 3 })
    end)
    vim.wait(100)
    local reply_buf = require("review.forge.state").open_thread and vim.api.nvim_get_current_buf()
    local after = reply_buf and vim.bo[reply_buf].modifiable
    local body = stored_comments()[2].body
    finish()
    assert(not sending and vim.deep_equal(typed, { "Sent" }), vim.inspect({ sending, typed }))
    assert(body == "Sent" and after, vim.inspect({ body, after }))
end

-- A load already under way when a new thread is posted, reading the forge after it, shows it once, not again as
-- still sending.
function T.a_load_under_way_shows_a_posted_thread_once()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) }, 100)
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    local integration = assert(require("review.forge.state").integration)
    local threads = integration.threads
    -- Reads the forge later, like a forge's process partway through.
    integration.threads = function(...)
        local args = { ... }
        vim.defer_fn(function()
            threads(integration, unpack(args, 2))
        end, 150)
    end
    comment(4, "Looks off")
    h.input("<CR>")
    vim.defer_fn(require("review.forge").load, 50)
    local most = 0
    vim.wait(1000, function()
        most = math.max(most, #vim.tbl_keys(require("review.ui.threads.marks").rails_on(buf, 4)))
        return false
    end, 10)
    finish()
    assert(most == 1, most)
end

-- Without comments, the reply is right under the row with the thread's icon.
function T.a_new_thread_has_only_its_reply_under_its_icon()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) })
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    comment(4, "")
    local rows = vim.tbl_map(row_text, h.marks(buf, "review_threads", 4, 4)[1][4].virt_lines)
    finish()
    local icon = config.options.forge.local_icon
    assert(vim.deep_equal(rows, { icon, "test", "Reply", "" }), vim.inspect(rows))
end

-- Normal mode changes on a new thread's draft edit it, like on our comment.
function T.changes_on_a_new_threads_draft_edit_it()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    comment(4, "Looks off\nmore")
    h.input("<Esc>")
    h.input("dd")
    local editing = require("review.forge.state").open_thread ~= nil
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(editing and vim.deep_equal(lines, { "more" }), vim.inspect({ editing, lines }))
end

-- Esc keeps it, in its reply in normal mode. Left without writing, it goes away. Written, it stays as a draft,
-- which can be stepped into.
function T.a_comment_left_empty_goes_away_and_written_stays()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    h.input(":lua require('review').comment()<CR>")
    h.input("<Esc>")
    local after_esc = {
        #h.marks(buf, "review_threads", 4, 4),
        require("review.forge.state").open_thread ~= nil,
    }
    h.input("q")
    local after_leaving = #h.marks(buf, "review_threads", 4, 4)
    comment(5, "Draft")
    h.input("<Esc>")
    h.input("q")
    local draft_rows = rows_under(buf, 5)
    vim.api.nvim_set_current_win(main)
    h.input("5G")
    h.input("j")
    local stepped_in = vim.api.nvim_get_current_win() ~= main
    vim.api.nvim_set_current_win(main)
    local stored = #stored_threads()
    finish()
    assert(vim.deep_equal(after_esc, { 1, true }), vim.inspect(after_esc))
    assert(after_leaving == 0, after_leaving)
    assert(draft_rows[#draft_rows] == "Draft", vim.inspect(draft_rows))
    assert(stepped_in, "not stepped into the draft")
    assert(stored == 1, stored)
end

-- Forges place threads at a commit, which lines changed locally are not in yet.
function T.uncommitted_lines_cannot_be_commented()
    h.repo(h.lines(8), h.lines(8), h.edit(h.lines(8), { [3] = "local 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) })
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    local notify, warned = vim.notify, ""
    vim.notify = function(message)
        warned = message
    end
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    require("review").comment()
    vim.notify = notify
    local opened = require("review.forge.state").open_thread ~= nil
    finish()
    assert(not opened, "opened")
    assert(warned == "Line not committed", warned)
end

-- With times shown, each header says when, as "time author", and nothing for comments without one.
function T.comment_times_show_before_their_authors()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local timed = thread(3, "Why?")
    local today = os.date("*t")
    local function at(days_ago)
        return os.time({
            year = today.year,
            month = today.month,
            day = today.day - days_ago,
            hour = 5,
            min = 6,
        })
    end
    timed.comments[1].time = at(0)
    table.insert(timed.comments, { author = "you", body = "Because" })
    table.insert(timed.comments, { author = "other", body = "Yes", time = at(1) })
    table.insert(timed.comments, { author = "other", body = "No", time = at(3) })
    config.options.forge.times = true
    local buf = review({ timed })
    local shown = marked(buf)[3]
    config.options.forge.times = false
    require("review.forge").redraw(buf)
    local hidden = marked(buf)[3]
    reply(3, "Later")
    h.input("<CR>")
    vim.wait(1000, function()
        return #stored_comments() == 5
    end)
    local stored = stored_comments()[5]
    finish()
    -- Not from today, how many days ago instead.
    assert(shown[1] == "05:06 reviewer", vim.inspect(shown))
    assert(shown[5] == "1 day ago other" and shown[7] == "3 days ago other", vim.inspect(shown))
    local time_hl = vim.api.nvim_get_hl(0, { name = "ReviewThreadTime" })
    assert(time_hl.link == "Comment", vim.inspect(time_hl))
    assert(shown[3] == "you", vim.inspect(shown))
    assert(hidden[1] == "reviewer", vim.inspect(hidden))
    assert(
        type(stored.time) == "number" and math.abs(stored.time - os.time()) < 60,
        vim.inspect(stored)
    )
end

-- Opened, the reply is like a comment: under our name, its draft, or a placeholder in the placeholder's group.
function T.threads_end_in_a_reply_under_our_name()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    reply(3, "")
    local shown = reply_rows(buf, 3)
    local rows = thread_rows(buf, 3)
    local placeholder_group
    for _, chunk in ipairs(rows[#rows]) do
        if vim.startswith(chunk[1], "Reply") then
            placeholder_group = chunk[2]
        end
    end
    finish()
    assert(vim.deep_equal(shown, { "test", "Reply" }), vim.inspect(shown))
    assert(top_group(placeholder_group) == "ReviewThreadPlaceholder", vim.inspect(rows[#rows]))
end

function T.the_reply_opens_over_the_prompt()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    local main = vim.api.nvim_get_current_win()
    reply(3, "")
    local float = vim.api.nvim_win_get_config(0)
    local prompt_row = #rows_under(buf, 3)
    vim.cmd.redraw()
    local float_top, prompt_top =
        vim.fn.win_screenpos(0)[1],
        -- Past the empty first row.
        vim.fn.screenpos(main, 3, 1).row + border_rows("top") + 1 + prompt_row
    -- After the rail and its spaces, from the window's first column.
    local float_left, prompt_left =
        text_left(), vim.fn.win_screenpos(main)[2] + text_col_in_thread()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(float.relative ~= "", vim.inspect(float))
    assert(float_top == prompt_top, vim.inspect({ float_top, prompt_top }))
    assert(float_left == prompt_left, vim.inspect({ float_left, prompt_left }))
end

function T.a_reply_posts_to_the_thread_and_shows_under_it()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    reply(3, "Because\nreasons")
    h.press("<CR>")
    vim.wait(1000, function()
        return #(marked(buf)[3] or {}) > 2
    end)
    local comments, shown, in_float, written =
        stored_comments(),
        marked(buf),
        vim.api.nvim_win_get_config(0).relative ~= "",
        vim.api.nvim_buf_get_lines(0, 0, -1, false)
    finish()
    assert(#comments == 2 and comments[2].body == "Because\nreasons", vim.inspect(comments))
    assert(
        vim.deep_equal(vim.list_slice(shown[3], 3), { comments[2].author, "Because", "reasons" }),
        vim.inspect(shown)
    )
    -- Still in the reply, emptied for the next.
    assert(in_float and vim.deep_equal(written, { "" }), vim.inspect({ in_float, written }))
end

-- The status at the top right of the row of the thread under the line, nil without one.
local function status_at(buf, line, row)
    for _, chunk in ipairs(thread_rows(buf, line)[row] or {}) do
        if chunk[2] == "ReviewThreadDirty" or chunk[2] == "ReviewThreadSending" then
            return chunk
        end
    end
end

-- Only the thread's icon on its top row, whether all of it is sent or not.
function T.a_threads_top_row_has_no_sync_status()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    local synced = top_row(buf, 3)
    reply(3, "Half")
    h.press("q")
    local unsynced = top_row(buf, 3)
    finish()
    local icon = config.options.forge.thread_icon
    for _, row in ipairs({ synced, unsynced }) do
        local text = vim.trim(rail_row(row):gsub(vim.pesc(config.options.forge.rail.left), "", 1))
        assert(text == icon, vim.inspect(row))
    end
end

-- Rows: the reviewer's comment, ours from 4, the reply on 7.
function T.only_comments_and_replies_with_changes_show_a_status_at_their_top_right()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local replied = thread(3, "Why?")
    table.insert(replied.comments, { author = "test", body = "Because" })
    local buf = review({ replied })
    local widths = rail_widths(buf, 3)
    local before = { status_at(buf, 3, 1), status_at(buf, 3, 4), status_at(buf, 3, 7) }
    reply(3, "Half")
    h.press("q")
    local replied_statuses = { status_at(buf, 3, 1), status_at(buf, 3, 4), status_at(buf, 3, 7) }
    local dirty_widths, reply_row = rail_widths(buf, 3), thread_rows(buf, 3)[7]
    finish()
    local dirty = { config.options.forge.dirty_icon, "ReviewThreadDirty" }
    assert(#vim.tbl_keys(before) == 0, vim.inspect(before))
    assert(
        replied_statuses[1] == nil
            and replied_statuses[2] == nil
            and vim.deep_equal(replied_statuses[3], dirty),
        vim.inspect(replied_statuses)
    )
    -- Room kept, so the thread keeps its width, with a space before the right rail.
    assert(widths[1] == dirty_widths[1], vim.inspect({ widths, dirty_widths }))
    assert(
        vim.deep_equal(reply_row[#reply_row - 3], dirty)
            and reply_row[#reply_row - 2][1] == " "
            and reply_row[#reply_row - 1][1] == config.options.forge.rail.right,
        vim.inspect(reply_row)
    )
    local dirty_hl, header_hl =
        vim.api.nvim_get_hl(0, { name = "ReviewThreadDirty", link = false }),
        vim.api.nvim_get_hl(0, { name = "ReviewThreadHeader", link = false })
    local sending_hl = vim.api.nvim_get_hl(0, { name = "ReviewThreadSending", link = false })
    assert(
        dirty_hl.fg == header_hl.fg
            and dirty_hl.bg == header_hl.bg
            and sending_hl.fg == header_hl.fg,
        vim.inspect({ dirty_hl, sending_hl })
    )
end

-- Empty icons and signs leave no gaps or stray spaces, and every row of a thread as wide.
function T.empty_icons_and_signs_keep_threads_even()
    local options = config.options
    local saved = vim.deepcopy({ signs = options.signs, forge = options.forge })
    options.signs = { committed = "", uncommitted = "", deleted_number = "" }
    options.forge.rail = { left = "", right = "" }
    for _, name in ipairs({
        "selected_icon",
        "thread_icon",
        "dirty_icon",
        "outdated_icon",
        "resolved_icon",
    }) do
        options.forge[name] = ""
    end
    options.forge.sending_icons = {}
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3", [4] = false }))
    vim.v.errmsg = ""
    local replied = thread(3, "Why?")
    table.insert(replied.comments, { author = "test", body = "Because" })
    local buf, panel_buf = review({ replied }, 300)
    local function widths()
        return vim.tbl_map(width_of, h.marks(buf, "review_threads", 3, 3)[1][4].virt_lines)
    end
    local synced = widths()
    reply(3, "Half")
    h.press("q")
    local dirty = widths()
    reply(3, "Sent")
    h.press("<CR>")
    vim.wait(150)
    local sending = widths()
    local header = rail_row(thread_rows(buf, 3)[1])
    local counts = panel_counts(panel_buf, "file.txt")
    local errmsg = vim.v.errmsg
    finish()
    options.signs, options.forge = saved.signs, saved.forge
    assert(errmsg == "", errmsg)
    for _, rows in ipairs({ synced, dirty, sending }) do
        for _, width in ipairs(rows) do
            assert(width == synced[1], vim.inspect({ synced, dirty, sending }))
        end
    end
    assert(vim.startswith(vim.trim(header), "reviewer"), vim.inspect(header))
    assert(counts == " 1 +1 -2 ", vim.inspect(counts))
end

-- The status at the row under the thread at the line, then the next two it changes to, waiting for each like a
-- spinner's frame.
local function next_frames(buf, line, row)
    local function frame()
        local chunk = status_at(buf, line, row)
        return chunk and chunk[2] == "ReviewThreadSending" and chunk[1] or nil
    end
    local frames = { frame() }
    for _ = 1, 2 do
        local last = frames[#frames]
        vim.wait(500, function()
            local now = frame()
            return now ~= nil and now ~= last
        end)
        frames[#frames + 1] = frame()
    end
    return frames
end

-- Spinning, as a forge's process takes a while, then nothing once it is up to date.
function T.a_reply_spins_on_its_prompt_while_it_is_sent()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") }, 600)
    reply(3, "Sent")
    h.press("<CR>")
    -- The prompt, under the comment and a blank row.
    local frames = next_frames(buf, 3, 4)
    local posted_early = #stored_comments()
    vim.wait(2000, function()
        return #(marked(buf)[3] or {}) > 2
    end)
    local rows = #thread_rows(buf, 3)
    local after = {}
    for row = 1, rows do
        after[#after + 1] = status_at(buf, 3, row)
    end
    finish()
    local icons = require("shared").options.spinner.frames
    for _, frame in ipairs(frames) do
        assert(vim.tbl_contains(icons, frame), vim.inspect(frames))
    end
    -- From the first, rather than where the last send left off.
    assert(frames[1] == icons[1], vim.inspect(frames))
    assert(frames[1] ~= frames[2] and frames[2] ~= frames[3], vim.inspect(frames))
    assert(posted_early == 1, posted_early)
    assert(#after == 0, vim.inspect(after))
end

-- At its own rate, not shared's, as it is a status rather than a loading spinner.
function T.a_sending_status_turns_at_its_rate()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    config.options.forge.sending_rate = 20
    local buf = review({ thread(3, "Why?") }, 600)
    reply(3, "Sent")
    h.press("<CR>")
    local started = vim.uv.hrtime()
    local frames = next_frames(buf, 3, 4)
    local took = (vim.uv.hrtime() - started) / 1e6
    vim.wait(2000, function()
        return #(marked(buf)[3] or {}) > 2
    end)
    config.options.forge.sending_rate = nil
    finish()
    assert(frames[3] and took < 120, vim.inspect({ frames, took }))
end

-- The spinner stops while hidden, as nothing shows it.
function T.a_reply_sending_spins_again_once_threads_show_again()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") }, 600)
    reply(3, "Sent")
    h.press("<CR>")
    require("review").toggle_threads()
    vim.wait(150)
    require("review").toggle_threads()
    local frames = next_frames(buf, 3, 4)
    vim.wait(2000, function()
        return #(marked(buf)[3] or {}) > 2
    end)
    finish()
    assert(frames[1] ~= frames[2] and frames[2] ~= frames[3], vim.inspect(frames))
end

function T.a_closed_reply_keeps_its_draft_on_the_prompt()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    reply(3, "Half")
    h.press("q")
    local rows, comments = rows_under(buf, 3), stored_comments()
    require("review").reply()
    local reopened = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    h.press("q")
    finish()
    assert(rows[#rows] == "Half" and #comments == 1, vim.inspect({ rows, comments }))
    assert(vim.deep_equal(reopened, { "Half" }), vim.inspect(reopened))
end

function T.the_prompt_grows_with_the_draft()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    local main = vim.api.nvim_get_current_win()
    reply(3, "One\nTwo")
    local rows, height = rows_under(buf, 3), vim.api.nvim_win_get_height(0)
    h.press("q")
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        vim.deep_equal(vim.list_slice(rows, #rows - 2), { "test", "One", "Two" }) and height == 2,
        vim.inspect({ rows, height })
    )
end

-- Stepping into threads

-- Reviews with threads on lines 3 and 5, the cursor on the main window.
local function review_to_step(mock_delay)
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?"), thread(5, "And this?", { id = 5 }) }, mock_delay)
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    return buf, main
end

local function in_view(main)
    local winid = vim.api.nvim_get_current_win()
    return winid ~= main and vim.api.nvim_win_get_config(winid).relative ~= ""
end

-- The screen row of the text of a section of the thread under the line, by its row in the thread from the top row.
local function section_top(main, line, row)
    return vim.fn.screenpos(main, line, 1).row + border_rows("top") + row
end

function T.j_on_a_threads_line_steps_into_its_first_comment_over_its_text()
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    local stepped_in, lines, cursor =
        in_view(main), vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.fn.line(".")
    vim.cmd.redraw()
    local view_top, view_left = vim.fn.win_screenpos(0)[1], text_left()
    -- Under the top row and the comment's header, after the rail and its spaces.
    local text_top, text_left =
        section_top(main, 3, 3), vim.fn.win_screenpos(main)[2] + text_col_in_thread()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(stepped_in and cursor == 1, vim.inspect({ stepped_in, cursor }))
    assert(vim.deep_equal(lines, { "Why?" }), vim.inspect(lines))
    assert(
        view_top == text_top and view_left == text_left,
        vim.inspect({ view_top, text_top, view_left, text_left })
    )
end

-- Its window's options are its own, so windows opened later keep the user's.
function T.stepping_into_a_thread_keeps_the_global_options()
    local global = { scrolloff = 7, number = true, wrap = false, statuscolumn = "" }
    for name, value in pairs(global) do
        vim.go[name] = value
    end
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    local stepped_in, after = in_view(main), {}
    for name in pairs(global) do
        after[name] = vim.go[name]
    end
    vim.api.nvim_set_current_win(main)
    finish()
    vim.go.scrolloff, vim.go.number, vim.go.wrap = 0, false, true
    assert(stepped_in, "not in the thread")
    assert(vim.deep_equal(after, global), vim.inspect(after))
end

-- Like E36 seen there without a known cause: only the thread closes, saying why, and the threads keep going.
function T.a_thread_whose_section_fails_to_show_closes_alone()
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    local stepped_in = in_view(main)
    local failing = vim.api.nvim_create_autocmd("BufWinEnter", {
        callback = function()
            if vim.api.nvim_win_get_config(0).relative ~= "" then
                error("Vim:E36: Not enough room")
            end
        end,
    })
    local messages = notified(function()
        h.input("j")
        vim.wait(20)
    end)
    vim.api.nvim_del_autocmd(failing)
    local open, active = require("review.forge.state").open_thread, forge().active()
    finish()
    assert(stepped_in and active and not open, vim.inspect({ stepped_in, active, open ~= nil }))
    assert(
        #messages == 1
            and messages[1].message:find("E36")
            and messages[1].level == vim.log.levels.WARN,
        vim.inspect(messages)
    )
end

-- Through its comment and its buttons.
function T.moving_past_the_thread_steps_out_to_the_lines_around_it()
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    h.input("j")
    local on_buttons = require("review.forge.state").open_thread.comment == "buttons"
    h.input("j")
    local below, below_line = vim.api.nvim_get_current_win() == main, vim.fn.line(".")
    h.input("k")
    local open = assert(require("review.forge.state").open_thread)
    local back_in = in_view(main) and open.comment == "buttons"
    h.input("k")
    h.input("k")
    local above, above_line = vim.api.nvim_get_current_win() == main, vim.fn.line(".")
    finish()
    assert(on_buttons, "not on the buttons")
    assert(below and below_line == 4, vim.inspect({ below, below_line }))
    assert(back_in, "not back on the buttons")
    assert(above and above_line == 3, vim.inspect({ above, above_line }))
end

-- j cannot move off the last line, so it steps into the thread under it itself.
function T.j_on_the_last_line_steps_into_its_thread()
    h.repo(h.lines(5), h.edit(h.lines(5), { [5] = "mod 5" }))
    local buf = review({ thread(5, "Last") })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.input("5G")
    h.input("j")
    local stepped_in, lines = in_view(main), vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(stepped_in and vim.deep_equal(lines, { "Last" }), vim.inspect({ stepped_in, lines }))
end

-- CursorMoved does not fire when the cursor goes where it last fired in the window, here in another file.
function T.j_steps_in_after_a_move_without_cursor_moved()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    h.write("other.txt", h.lines(5))
    local buf = review({ thread(3, "Why?") })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.cmd.edit("other.txt")
    h.input("3G")
    vim.cmd.buffer(buf)
    vim.cmd("normal! 3G")
    h.input("j")
    local stepped_in = in_view(main)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(stepped_in, "not in the thread")
end

function T.moving_by_more_than_a_line_skips_threads()
    local _, main = review_to_step()
    h.input("2G")
    h.input("2j")
    local stayed, line = vim.api.nvim_get_current_win() == main, vim.fn.line(".")
    finish()
    assert(stayed and line == 4, vim.inspect({ stayed, line }))
end

-- To the ends of threads, on their replies, like ]M: first the end of the thread the cursor is in. Starts and ends
-- in the order they show, like ]m and ]M: back from an end to its own thread's start, and on from a start to its own
-- end.
function T.jumping_to_thread_ends_goes_to_their_replies()
    review_to_step()
    local review_api, jumped = require("review"), {}
    for _, jumps in ipairs({
        { "next_thread", "next_thread_end", "next_thread_end", "prev_thread_end" },
        { "next_thread_end", "prev_thread", "next_thread_end", "next_thread", "prev_thread_end" },
    }) do
        h.input("1G")
        for _, jump in ipairs(jumps) do
            review_api[jump]()
            local open = require("review.forge.state").open_thread
            table.insert(jumped, { open and open.thread.id, open and open.comment == "buttons" })
        end
        h.input("q")
    end
    finish()
    local expected = {
        { 3, false },
        { 3, true },
        { 5, true },
        { 3, true },
        { 3, true },
        { 3, false },
        { 3, true },
        { 5, false },
        { 3, true },
    }
    assert(vim.deep_equal(jumped, expected), vim.inspect(jumped))
end

-- On the reply, p and a paste from the terminal write what they paste.
function T.pasting_on_the_reply_writes_it()
    local _, main = review_to_step()
    local state, pasted = require("review.forge.state"), {}
    for _, paste in ipairs({
        function()
            vim.fn.setreg('"', "From p")
            h.input("p")
        end,
        function()
            h.input("<CR>")
            vim.paste({ "From the", "terminal" }, -1)
            h.input("<Esc>")
        end,
    }) do
        h.input("3G")
        h.input("j")
        h.input("j")
        paste()
        local open = assert(state.open_thread)
        table.insert(pasted, vim.api.nvim_buf_get_lines(open.buf, 0, -1, false))
        h.input("q")
        state.drafts:drop(open.thread)
        vim.api.nvim_set_current_win(main)
    end
    finish()
    assert(
        vim.deep_equal(pasted, { { "From p" }, { "From the", "terminal" } }),
        vim.inspect(pasted)
    )
end

-- With i and text typed at once, the text after the key in the typeahead, and i again writing under the cursor.
function T.i_in_a_thread_writes_a_reply_on_its_prompt()
    local buf, main = review_to_step()
    h.input("3G")
    h.input("j")
    h.input("iThanks<Esc>")
    local typed = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    h.input("i")
    local mode, writable =
        vim.api.nvim_get_mode().mode, vim.bo.modifiable and vim.bo.buftype == "nofile"
    h.input("X<Esc>")
    local under = rows_under(buf, 3)
    -- Enter in insert mode is a new line, in normal mode it posts.
    h.input("A<CR>a lot<Esc>")
    h.input("<CR>")
    vim.wait(1000, function()
        return #(marked(buf)[3] or {}) > 2
    end)
    local shown, after_mode = marked(buf)[3], vim.api.nvim_get_mode().mode
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.deep_equal(typed, { "Thanks" }), vim.inspect(typed))
    assert(mode == "i" and writable, vim.inspect({ mode, writable }))
    assert(under[#under] == "ThankXs", vim.inspect(under))
    assert(
        vim.deep_equal(vim.list_slice(shown, #shown - 1), { "ThankXs", "a lot" }),
        vim.inspect(shown)
    )
    assert(after_mode == "n", after_mode)
end

-- Its line rather than the one below, for the cursorline.
function T.the_code_cursor_stays_on_the_threads_line_while_in_it()
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    local line = vim.api.nvim_win_get_cursor(main)[1]
    h.input("j")
    h.input("j")
    local after = vim.api.nvim_win_get_cursor(main)[1]
    finish()
    assert(line == 3 and after == 4, vim.inspect({ line, after }))
end

function T.hiding_threads_closes_the_reply_and_the_thread()
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    h.input("i")
    vim.cmd.stopinsert()
    require("review").toggle_threads()
    local floats = vim.tbl_filter(function(winid)
        return vim.api.nvim_win_get_config(winid).relative ~= ""
    end, vim.api.nvim_list_wins())
    local current = vim.api.nvim_get_current_win()
    require("review").toggle_threads()
    finish()
    assert(#floats == 0 and current == main, vim.inspect({ floats, current, main }))
end

-- Commenting shows the threads again, rather than typing into the code.
function T.commenting_while_threads_are_hidden_shows_them()
    local buf, main = review_to_step()
    require("review").toggle_threads()
    h.input("2G")
    h.input("<Cmd>lua require('review').comment()<CR>Hidden<Esc>")
    local code, shown =
        vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1], require("review").threads_shown()
    local draft = vim.api.nvim_get_current_buf() ~= buf and vim.api.nvim_get_current_line()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(code == "line 2" and shown and draft == "Hidden", vim.inspect({ code, shown, draft }))
end

-- Toggling the view, which changes the rows above a thread, moves the window of the thread's section with it.
function T.toggling_the_view_moves_the_threads_window()
    h.repo(h.lines(12), h.edit(h.lines(12), { [3] = "mod 3" }))
    local buf = review({ thread(10, "Why?") })
    local main = vim.fn.win_findbuf(buf)[1]
    local session = require("review.session")
    session.review({ session.files[1].repo_path }, 1)
    require("review").view("all")
    vim.api.nvim_set_current_win(main)
    h.input("10G")
    h.input("j")
    local open = assert(require("review.forge.state").open_thread)
    local before = vim.api.nvim_win_get_config(open.winid).row
    require("review").toggle_view()
    local toggled = vim.api.nvim_win_get_config(open.winid).row
    open:place()
    local placed = vim.api.nvim_win_get_config(open.winid).row
    require("review").view("since_review")
    finish()
    assert(toggled == placed and placed ~= before, vim.inspect({ before, toggled, placed }))
end

-- The thread's window and the reply's.
function T.the_thread_view_follows_its_line_and_hides_off_screen()
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = "mod 50" }))
    local buf = review({ thread(50, "Why?") })
    local main = vim.fn.win_findbuf(buf)[1]
    local function scroll(win, keys)
        vim.api.nvim_win_call(main, function()
            vim.cmd("normal! " .. keys)
        end)
        -- Headless Neovim has no screen to fire it.
        vim.api.nvim_exec_autocmds("WinScrolled", { group = "review_forge" })
        vim.cmd.redraw()
        return vim.fn.win_screenpos(win)[1], vim.api.nvim_win_get_config(win).hide
    end
    vim.api.nvim_set_current_win(main)
    vim.cmd("normal! 50Gzt")
    h.input("j")
    local view = vim.api.nvim_get_current_win()
    local view_top, view_hidden = scroll(view, "40Gzt")
    local thread_top = section_top(main, 50, 3)
    local _, view_off = scroll(view, "80Gzt")
    vim.api.nvim_set_current_win(main)
    vim.cmd("normal! 50Gzt")
    reply(50, "")
    local reply_win = vim.api.nvim_get_current_win()
    local reply_top, reply_hidden = scroll(reply_win, "40Gzt")
    -- Past the empty first row.
    local prompt_top = vim.fn.screenpos(main, 50, 1).row
        + border_rows("top")
        + 1
        + #rows_under(buf, 50)
    local _, reply_off = scroll(reply_win, "80Gzt")
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        view ~= main and view_top == thread_top and not view_hidden,
        vim.inspect({ view_top, thread_top, view_hidden })
    )
    assert(
        reply_top == prompt_top and not reply_hidden,
        vim.inspect({ reply_top, prompt_top, reply_hidden })
    )
    assert(view_off and reply_off, vim.inspect({ view_off, reply_off }))
end

function T.thread_floats_have_no_border_whatever_winborder_is()
    local winborder = vim.o.winborder
    vim.o.winborder = "rounded"
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    local view_border = vim.api.nvim_win_get_config(0).border
    h.input("i")
    local reply_border = vim.api.nvim_win_get_config(0).border
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    vim.o.winborder = winborder
    assert(
        view_border == "none" and reply_border == "none",
        vim.inspect({ view_border, reply_border })
    )
end

-- Run in the code's window, which the thread follows, as the thread has no lines to scroll.
function T.scrolling_in_a_thread_scrolls_the_code()
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = "mod 50" }))
    local buf = review({ thread(50, "Why?") })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.cmd("normal! 50Gzt")
    h.input("j")
    local view = vim.api.nvim_get_current_win()
    h.input("zz")
    vim.cmd.redraw()
    local centered_top, still_in = vim.fn.line("w0", main), vim.api.nvim_get_current_win() == view
    local view_top, thread_top = vim.fn.win_screenpos(view)[1], section_top(main, 50, 3)
    h.input("<C-d>")
    local stepped_out, line = vim.api.nvim_get_current_win() == main, vim.fn.line(".")
    finish()
    assert(
        still_in and centered_top < 50 and view_top == thread_top,
        vim.inspect({ still_in, centered_top, view_top, thread_top })
    )
    assert(stepped_out and line > 50, vim.inspect({ stepped_out, line }))
end

-- From any row of a thread, even with its line scrolled off, the thread showing only in the window.
function T.zz_zt_and_zb_in_a_thread_move_its_cursor_row_like_in_code()
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = "mod 50" }))
    local body = table.concat(
        vim.tbl_map(function(i)
            return "Line " .. i
        end, vim.fn.range(1, 30)),
        "\n"
    )
    local buf = review({ thread(50, body) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.cmd("normal! 50Gzt")
    h.input("j")
    h.input("25j")
    local top, height = vim.fn.win_screenpos(main)[1], vim.api.nvim_win_get_height(main)
    local results = {}
    for _, key in ipairs({ "zz", "zt", "zb" }) do
        h.input(key)
        vim.cmd.redraw()
        local view = vim.api.nvim_get_current_win()
        local view_top = vim.fn.win_screenpos(view)[1]
        results[key] = {
            in_view = view ~= main,
            row = vim.fn.line("."),
            screen_row = vim.fn.screenpos(view, vim.fn.line("."), 1).row,
            inside = view_top >= top
                and view_top + vim.api.nvim_win_get_height(view) - 1 <= top + height - 1,
        }
    end
    vim.api.nvim_set_current_win(main)
    finish()
    local targets = { zz = top + math.floor((height - 1) / 2), zt = top, zb = top + height - 1 }
    for key, result in pairs(results) do
        assert(result.in_view and result.row == 26 and result.inside, vim.inspect({ key, result }))
        assert(result.screen_row == targets[key], vim.inspect({ key, result, targets[key] }))
    end
end

-- Stepping down through a thread with zz on each row, from the line above it to the line below, centres each.
function T.zz_on_each_row_through_a_thread_centres_it()
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = ("long "):rep(100) }))
    local buf = review({ thread(50, "Why?") })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.cmd("normal! 50G")
    local top, height = vim.fn.win_screenpos(main)[1], vim.api.nvim_win_get_height(main)
    local middle = top + math.floor((height - 1) / 2)
    local rows = {}
    for _ = 1, 6 do
        h.input("zz")
        vim.cmd.redraw()
        local win = vim.api.nvim_get_current_win()
        table.insert(rows, {
            topline = vim.fn.line("w0", main),
            in_view = win ~= main,
            line = vim.fn.line("."),
            row = vim.fn.screenpos(win, vim.fn.line("."), 1).row,
        })
        h.input("j")
    end
    vim.api.nvim_set_current_win(main)
    finish()
    for _, row in ipairs(rows) do
        assert(row.row == middle, vim.inspect({ middle = middle, rows = rows }))
    end
end

-- A thread on line 50 of 100, by default with 30 lines of text, taller than half the window.
local function review_tall_thread(body_lines)
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = "mod 50" }))
    local body = table.concat(
        vim.tbl_map(function(i)
            return "Line " .. i
        end, vim.fn.range(1, body_lines or 30)),
        "\n"
    )
    local buf = review({ thread(50, body) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    return buf, main
end

-- Ctrl-e and Ctrl-y scroll a screen row each, threads' rows too, and push the cursor off a line scrolled out of the
-- window onto what is now at its edge, a thread's text when there.
function T.ctrl_e_and_ctrl_y_scroll_by_screen_rows()
    local _, main = review_tall_thread(5)
    local screen = require("review.ui.threads.screen")
    h.input("50G")
    h.input("zt")
    local before = screen.top_row(main)
    h.input("<C-e>")
    local down, down_in = screen.top_row(main) - before, in_view(main)
    h.input("q")
    vim.api.nvim_set_current_win(main)
    h.input("70G")
    h.input("51G")
    h.input("zb")
    before = screen.top_row(main)
    h.input("<C-y>")
    local up, up_in = before - screen.top_row(main), in_view(main)
    finish()
    assert(down == 1 and down_in, vim.inspect({ down, down_in }))
    assert(up == 1 and up_in, vim.inspect({ up, up_in }))
end

-- With no line after it to measure.
function T.scrolling_in_a_thread_on_the_last_line_keeps_threads_on()
    h.repo(h.lines(30), h.edit(h.lines(30), { [30] = "mod 30" }))
    local buf = review({ thread(30, "Last") })
    vim.api.nvim_set_current_win(vim.fn.win_findbuf(buf)[1])
    h.input("30G")
    require("review").next_thread()
    h.input("<C-y>")
    h.input("<C-e>")
    local active = forge().active()
    finish()
    assert(active, "threads stopped")
end

-- A wrapped comment's rows scroll off the top one by one, leaving its last rows shown, the cursor on the first row
-- still shown, and smoothscroll's marker before the text rather than over it, unseen on the thread's background.
function T.a_wrapped_comment_scrolls_off_by_rows()
    local words = {}
    for i = 1, 60 do
        table.insert(words, "word" .. i)
    end
    vim.api.nvim_set_hl(0, "DiagnosticVirtualLinesInfo", { fg = "#0000ff", bg = "#111111" })
    config.set_highlights()
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = "mod 50" }))
    local buf = review({ thread(50, table.concat(words, " ")) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.api.nvim_win_resize(main, 60, -1)
    h.flush()
    h.input("50G")
    h.input("zt")
    local top, left = unpack(vim.fn.win_screenpos(main))
    local function screen_rows()
        vim.cmd.redraw()
        local rows = {}
        for row = top, top + 8 do
            local text = ""
            for col = left, left + 59 do
                text = text .. vim.fn.screenstring(row, col)
            end
            local forge = config.options.forge
            for _, cell in ipairs({ forge.rail.left, forge.rail.right, forge.thread_icon }) do
                text = text:gsub(vim.pesc(cell), "")
            end
            table.insert(rows, vim.trim(text))
        end
        return rows
    end
    -- To the text's first row at the top, then two rows of it off.
    for _ = 1, 10 do
        if vim.startswith(screen_rows()[1], "word1 ") then
            break
        end
        h.input("<C-e>")
    end
    h.input("2<C-e>")
    local rows = screen_rows()
    local first_row = ""
    for col = left, left + 59 do
        first_row = first_row .. vim.fn.screenstring(top, col)
    end
    local cursor_row = vim.fn.screenpos(0, vim.fn.line("."), vim.fn.col(".")).row
    local rail_win = require("review.forge.state").open_thread.rail.winid
    local cell_group = vim.wo[rail_win].winhighlight:match("NormalFloat:(%w+)")
    local rail_bg = vim.api.nvim_get_hl(0, { name = cell_group, link = false }).bg
    local hidden = vim.wo.winhighlight:match("NonText:(%w+)")
    local marker = hidden and vim.api.nvim_get_hl(0, { name = hidden, link = false }) or {}
    finish()
    vim.cmd("hi clear DiagnosticVirtualLinesInfo")
    config.set_highlights()
    assert(
        vim.startswith((rows[1]:gsub("^<+", "")), "word17 ") and rows[7] == "word59 word60",
        vim.inspect(rows)
    )
    assert(marker.fg == 0x111111 and marker.bg == 0x111111, vim.inspect({ hidden, marker }))
    -- The rail kept over the marker's first cell.
    local rail = vim.pesc(config.options.forge.rail.left)
    assert(first_row:gsub("<", " "):find(rail .. "%s*word17 "), first_row)
    assert(rail_bg == 0x111111, vim.inspect({ cell_group, rail_bg }))
    assert(cursor_row == top, vim.inspect({ cursor_row, top }))
end

-- Two cells after the text like the two before it, also on its widest rows. Not before the statuses at the right.
function T.text_keeps_two_cells_before_the_right_rail()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, ("word "):rep(80) .. ("x"):rep(300)) })
    local rows = thread_rows(buf, 3)
    finish()
    local right = config.options.forge.rail.right
    local narrowest
    for _, row in ipairs(rows) do
        if row[3][2] ~= "ReviewThreadHeader" then
            local before = (rail_row(row) .. right):match("( *)" .. vim.pesc(right) .. "$")
            narrowest = math.min(narrowest or #before, #before)
        end
    end
    assert(narrowest == 2, vim.inspect({ narrowest, rows }))
end

-- Down through a long comment, every row of its text shows in the float, none cut to @@@.
function T.j_through_a_long_comment_shows_all_its_rows()
    -- Wider than the text by less than the window's gutter, so it wraps once the gutter is drawn.
    local body = table.concat({ "Title", "", ("word "):rep(30), ("x"):rep(118) }, "\n")
    h.repo(h.lines(40), h.edit(h.lines(40), { [3] = "mod 3" }))
    local buf = review({ thread(3, body) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.input("3G")
    local cut = {}
    for _ = 1, 20 do
        h.input("j")
        vim.cmd.redraw()
        local winid = vim.api.nvim_get_current_win()
        if winid ~= main then
            local height = vim.api.nvim_win_get_height(winid)
            local needed = vim.api.nvim_win_text_height(winid).all
            if needed > height then
                table.insert(cut, { line = vim.fn.line("."), height = height, needed = needed })
            end
        end
    end
    finish()
    assert(#cut == 0, vim.inspect(cut))
end

-- Whether the cursor shows in the window, with the view in it too.
local function cursor_in_window(main)
    vim.cmd.redraw()
    local top, height = vim.fn.win_screenpos(main)[1], vim.api.nvim_win_get_height(main)
    local row = vim.fn.screenpos(0, vim.fn.line("."), 1).row
    local view_top = vim.fn.win_screenpos(0)[1]
    local view_inside = view_top >= top
        and view_top + vim.api.nvim_win_get_height(0) - 1 <= top + height - 1
    return row >= top and row <= top + height - 1 and view_inside, row
end

-- The wheel over a thread scrolls the code with it, like over code, rather than the thread's rows.
function T.the_wheel_over_a_thread_scrolls_the_code()
    local _, main = review_tall_thread()
    vim.cmd("normal! 50Gzt")
    h.input("j")
    h.input("5j")
    local view, row = vim.api.nvim_get_current_win(), vim.fn.line(".")
    local before = vim.fn.screenpos(view, row, 1).row
    local position = vim.fn.win_screenpos(view)
    vim.api.nvim_input_mouse("wheel", "down", "", 0, position[1] + 2, position[2] + 5)
    h.input("")
    vim.cmd.redraw()
    local in_view = vim.api.nvim_get_current_win() == view
    local after = vim.fn.screenpos(view, row, 1).row
    -- At the window's top once the line is scrolled off.
    local line_row = vim.fn.screenpos(main, 50, 1).row
    local aligned = vim.fn.win_screenpos(view)[1]
        == math.max(line_row > 0 and section_top(main, 50, 3) or 0, vim.fn.win_screenpos(main)[1])
    vim.api.nvim_set_current_win(main)
    finish()
    local step = tonumber(vim.o.mousescroll:match("ver:(%d+)"))
    assert(
        in_view and after == before - step and aligned,
        vim.inspect({ in_view, before, after, aligned })
    )
end

-- Like the cursor moving past the window's edge in code. Its 48 rows are taller than the window.
function T.moving_in_a_thread_past_the_window_scrolls_the_code()
    local _, main = review_tall_thread(45)
    vim.cmd("normal! 50Gzt")
    h.input("j")
    local entered, entered_row = cursor_in_window(main)
    local under_line = vim.fn.win_screenpos(0)[1] == section_top(main, 50, 3)
    h.input("44j")
    h.input("j")
    local below, below_row = cursor_in_window(main)
    local at_end = require("review.forge.state").open_thread.comment == "buttons"
    -- At the window's bottom but for the bottom border and the next line, as Neovim shows the top line under
    -- virtual lines above it.
    local end_row = vim.fn.screenpos(0, vim.fn.line("."), 1).row
    local at_bottom = end_row
            == vim.fn.win_screenpos(main)[1] + vim.api.nvim_win_get_height(main) - 3 - border_rows(
                "bottom"
            )
        and vim.fn.screenpos(main, 51, 1).row == end_row + 2 + border_rows("bottom")
    h.input("k")
    h.input("44k")
    local above, above_row = cursor_in_window(main)
    local in_view = vim.api.nvim_get_current_win() ~= main
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        entered and under_line and below and above and at_end and at_bottom and in_view,
        vim.inspect({ entered_row, under_line, below_row, above_row, at_end, at_bottom, in_view })
    )
end

-- Ctrl-d and Ctrl-u scroll by screen rows, the threads' rows too, the cursor keeping its row, in a thread when one
-- is there.
function T.half_pages_count_the_threads_rows()
    local _, main = review_tall_thread(20)
    local function view_top()
        local view = vim.api.nvim_win_call(main, vim.fn.winsaveview)
        local before = { start_row = 0, end_row = view.topline - 2 }
        local above = view.topline > 1 and vim.api.nvim_win_text_height(main, before).all or 0
        local fill = vim.api.nvim_win_text_height(
            main,
            { start_row = view.topline - 1, end_row = view.topline - 1 }
        ).fill
        return above + fill - view.topfill
    end
    local function cursor_row()
        vim.cmd.redraw()
        local winid = vim.api.nvim_get_current_win()
        return vim.fn.screenpos(winid, vim.fn.line("."), 1).row - vim.fn.win_screenpos(main)[1]
    end
    vim.fn.winrestview({ topline = 40, lnum = 42 })
    h.input("")
    local top, row, scroll = view_top(), cursor_row(), vim.wo[main].scroll
    h.input("<C-d>")
    local down_top, down_row = view_top(), cursor_row()
    local in_thread = require("review.forge.state").open_thread ~= nil
    h.input("<C-u>")
    local up_top, up_row, up_line = view_top(), cursor_row(), vim.fn.line(".")
    local in_code = vim.api.nvim_get_current_win() == main
    finish()
    assert(
        down_top == top + scroll and down_row == row and in_thread,
        vim.inspect({ top, down_top, scroll, row, down_row, in_thread })
    )
    assert(
        up_top == top and up_row == row and in_code and up_line == 42,
        vim.inspect({ top, up_top, row, up_row, in_code, up_line })
    )
end

-- Stepping into a thread scrolls only as far as the cursor needs, like j in code, and not at all when it shows.
function T.stepping_into_a_thread_scrolls_only_as_needed()
    local _, main = review_tall_thread(5)
    local top, height = vim.fn.win_screenpos(main)[1], vim.api.nvim_win_get_height(main)
    local function step_in(view, key)
        vim.api.nvim_set_current_win(main)
        -- Through a line two away, as one away would step in.
        vim.fn.winrestview(vim.tbl_extend("force", view, { lnum = view.lnum + 2 }))
        h.input("")
        vim.fn.winrestview(view)
        h.input("")
        local before = vim.fn.winsaveview()
        h.input(key or "j")
        vim.cmd.redraw()
        local view = vim.api.nvim_get_current_win()
        local row = vim.fn.screenpos(view, vim.fn.line("."), 1).row
        local after = vim.api.nvim_win_call(main, vim.fn.winsaveview)
        h.input("q")
        return row, { before.topline, before.topfill }, { after.topline, after.topfill }
    end
    -- The thread's line on the window's last row, the thread under it off screen.
    local bottom_row = step_in({ topline = 50 - height + 1, lnum = 50 })
    local middle_row, middle_before, middle_after = step_in({ topline = 40, lnum = 50 })
    -- Up from the line under the thread, at the window's top, onto the reply's row.
    local up_row = step_in({ topline = 51, topfill = 0, lnum = 51 }, "k")
    vim.api.nvim_set_current_win(main)
    finish()
    assert(bottom_row == top + height - 1, vim.inspect({ bottom_row, top + height - 1 }))
    assert(up_row == top, vim.inspect({ up_row, top }))
    assert(
        middle_row > top and vim.deep_equal(middle_before, middle_after),
        vim.inspect({ middle_row, middle_before, middle_after })
    )
end

-- At the window's bottom, j onto a wrapped line that only partly shows scrolls the code to show it, not stuck above.
function T.j_onto_a_wrapped_line_at_the_bottom_scrolls_it_into_view()
    h.repo(h.lines(100), h.edit(h.lines(100), { [50] = "mod 50" }))
    local body = table.concat({ "One", "Two", "Three", "Four", ("word "):rep(60) .. "end" }, "\n")
    local buf = review({ thread(50, body) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    vim.cmd("normal! 50Gzt")
    h.input("j")
    h.input("30<C-y>")
    local lines = {}
    for _ = 1, 8 do
        h.input("j")
        table.insert(lines, vim.api.nvim_get_current_win() == main and "code" or vim.fn.line("."))
    end
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.tbl_contains(lines, 5) and lines[#lines] == "code", vim.inspect(lines))
end

-- Its line scrolled off the top, the reply is still over its prompt.
function T.replying_in_a_thread_scrolled_past_its_line_opens_over_the_prompt()
    local _, main = review_tall_thread()
    vim.cmd("normal! 50Gzt")
    h.input("j")
    h.input("29j")
    h.input("j")
    h.input("zt")
    vim.cmd.redraw()
    local prompt_top = vim.fn.screenpos(0, vim.fn.line("."), 1).row
    local window_top = vim.fn.win_screenpos(main)[1]
    h.input("A")
    vim.cmd.redraw()
    local reply_top, mode = vim.fn.win_screenpos(0)[1], vim.api.nvim_get_mode().mode
    h.input("<Esc>")
    local back, back_row = cursor_in_window(main)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        mode == "i" and reply_top == prompt_top and prompt_top == window_top,
        vim.inspect({ mode, reply_top, prompt_top, window_top })
    )
    assert(back, back_row)
end

-- Closed on the right like on the left, but on the normal background, and without borders a rule in the rail's
-- colour between the rails where threads touch, so each stands apart. A cell short of the right rail, as the left
-- one sits at its cell's left edge, so the gaps match.
function T.threads_have_the_rail_on_both_sides()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "First", { id = 1 }), thread(3, "Second", { id = 2 }) })
    local rows = thread_rows(buf, 3)
    local virt_lines = h.marks(buf, "review_threads", 3, 3)[1][4].virt_lines
    local first, second = unpack(require("review.ui.threads.marks").rails_on(buf, 3))
    finish()
    local rail = config.options.forge.rail
    for _, row in ipairs(rows) do
        local closing = vim.tbl_filter(is_rail, row)
        local text = rail_row(row)
        assert(
            vim.startswith(text, rail.left)
                and vim.deep_equal(closing[#closing], { rail.right, "ReviewThreadRail" }),
            vim.inspect(row)
        )
        assert(vim.fn.strdisplaywidth(text) == vim.fn.strdisplaywidth(rail_row(rows[1])), text)
    end
    local between = first.first_row + first.rows
    local rule = virt_lines[between]
    local text = rule and rail_row(rule) or ""
    assert(
        second.first_row == between + 1
            and vim.startswith(text, rail.left)
            and vim.fn.strcharpart(text, 1):gsub("─", "") == " "
            and width_of(rule) == width_of(virt_lines[first.first_row]),
        vim.inspect({ between, second.first_row, rule })
    )
end

-- Each in a box: a border row above and below, from rail to rail, in the rail's colour. An empty border, as by
-- default, has no row.
function T.threads_on_one_line_are_each_boxed()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    local plain = h.marks(buf, "review_threads", 3, 3)[1][4].virt_lines
    finish()
    for _, row in ipairs(plain) do
        assert(#vim.tbl_filter(is_rail, row) > 1, vim.inspect(plain))
    end
    config.options.forge.border = { top = "━", bottom = "─" }
    buf = review({ thread(3, "First", { id = 1 }), thread(3, "Second", { id = 2 }) })
    local rows = h.marks(buf, "review_threads", 3, 3)[1][4].virt_lines
    finish()
    local borders = {}
    for i, row in ipairs(rows) do
        local rail = vim.tbl_filter(is_rail, row)
        if #rail == 1 then
            borders[#borders + 1] = i
            assert(width_of(rail) == width_of(vim.tbl_filter(is_rail, rows[2])), vim.inspect(row))
            assert(vim.deep_equal(rail[1][2], { "Normal", "ReviewThreadRail" }), vim.inspect(row))
            local text = vim.trim(rail[1][1])
            local char = (i == 1 or i == 10) and "━" or "─"
            assert(text:gsub(char, "") == "", text)
        end
    end
    assert(vim.deep_equal(borders, { 1, 9, 10, 18 }), vim.inspect(borders))
end

-- In one mark, so the window is over the rows of the thread it shows.
function T.threads_on_one_line_are_stepped_through_in_order()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "First", { id = 1 }), thread(3, "Second", { id = 2 }) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    local marks = #h.marks(buf, "review_threads", 3, 3)
    local function view()
        vim.cmd.redraw()
        return vim.api.nvim_get_current_line(),
            vim.fn.win_screenpos(0)[1] - vim.fn.screenpos(main, 3, 1).row
    end
    h.input("3G")
    h.input("j")
    local first, first_offset = view()
    local first_rows = require("review.ui.threads.marks").rails_on(buf, 3)[1].rows
    -- Past its reply.
    h.input("j")
    h.input("j")
    local second, second_offset = view()
    h.input("j")
    h.input("j")
    local out, line = vim.api.nvim_get_current_win() == main, vim.fn.line(".")
    finish()
    assert(marks == 1, marks)
    local top, bottom = border_rows("top"), border_rows("bottom")
    local rule = top + bottom == 0 and 1 or 0
    -- Under the top row and the header.
    assert(first == "First" and first_offset == top + 3, vim.inspect({ first, first_offset }))
    assert(
        -- Past the first's top border, rows and bottom border, the rule without borders, and the second's top border.
        second == "Second" and second_offset == 2 * top + bottom + rule + first_rows + 3,
        vim.inspect({ second, second_offset, first_rows })
    )
    assert(out and line == 4, vim.inspect({ out, line }))
end

-- Editing

-- Steps into a thread on line 3 with a reviewer's comment, then the tests' git user's, onto that comment.
local function step_to_own_comment(body, more_comments, mock_delay)
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local replied = thread(3, "Why?")
    table.insert(replied.comments, { author = "test", body = body or "Because" })
    vim.list_extend(replied.comments, more_comments or {})
    local buf = review({ replied }, mock_delay)
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.input("3G")
    h.input("j")
    h.input("j")
    return buf, main
end

-- From the thread, gg and G go through the code, with a count too, like from the code's window.
function T.gg_and_g_in_a_thread_move_through_the_code()
    h.repo(h.lines(9), h.edit(h.lines(9), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    local main = vim.fn.win_findbuf(buf)[1]
    local landed = {}
    for _, keys in ipairs({ "gg", "G", "7G" }) do
        vim.api.nvim_set_current_win(main)
        h.input("3G")
        h.input("j")
        local in_thread = require("review.forge.state").open_thread ~= nil
        h.input(keys)
        local open = require("review.forge.state").open_thread
        table.insert(landed, {
            in_thread,
            vim.api.nvim_get_current_win() == main and vim.fn.line(".") or "thread",
            open == nil,
        })
    end
    finish()
    assert(
        vim.deep_equal(landed, { { true, 1, true }, { true, 9, true }, { true, 7, true } }),
        vim.inspect(landed)
    )
end

-- From the thread, windows split, resize and close the code's, the thread closing first.
function T.window_commands_in_a_thread_act_on_the_code_window()
    local buf, main = step_to_own_comment()
    local function windows()
        return vim.tbl_filter(function(winid)
            return vim.api.nvim_win_get_config(winid).relative == ""
        end, vim.api.nvim_tabpage_list_wins(0))
    end
    local function after(keys)
        local before = #windows()
        h.input(keys)
        local shown = vim.tbl_map(vim.api.nvim_win_get_buf, vim.api.nvim_tabpage_list_wins(0))
        local result = {
            added = #windows() - before,
            thread_shown = vim.tbl_contains(shown, buf) and vim.bo.buftype == "nofile",
        }
        vim.cmd("close")
        vim.api.nvim_set_current_win(main)
        return result
    end
    local keyed = after("<C-w>v")
    h.input("3G")
    h.input("j")
    h.input("j")
    local typed = after(":split<CR>")
    finish()
    assert(vim.deep_equal(keyed, { added = 1, thread_shown = false }), vim.inspect(keyed))
    assert(vim.deep_equal(typed, { added = 1, thread_shown = false }), vim.inspect(typed))
end

function T.i_on_your_comment_edits_it_over_its_text()
    local buf, main = step_to_own_comment()
    h.input("A")
    local editing = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd.redraw()
    local float_top, text_top =
        vim.fn.win_screenpos(0)[1], vim.fn.screenpos(main, 3, 1).row + 6 + border_rows("top")
    local float_left, text_col = text_left(), vim.fn.win_screenpos(main)[2] + text_col_in_thread()
    h.input(" more<Esc>")
    h.input("<CR>")
    vim.wait(1000, function()
        return stored_comments()[2].body ~= "Because"
    end)
    vim.wait(1000, function()
        return vim.tbl_contains(marked(buf)[3] or {}, "Because more")
    end)
    local comments, shown, row = stored_comments(), marked(buf)[3], vim.fn.line(".")
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.deep_equal(editing, { "Because" }), vim.inspect(editing))
    assert(row == 1, row)
    assert(
        float_top == text_top and float_left == text_col,
        vim.inspect({ float_top, text_top, float_left, text_col })
    )
    assert(#comments == 2 and comments[2].body == "Because more", vim.inspect(comments))
    assert(shown[#shown] == "Because more", vim.inspect(shown))
end

-- A new line under the text, keeping it.
function T.o_on_your_comment_opens_a_line_under_it()
    local buf, main = step_to_own_comment()
    h.input("o")
    -- Before typing, the float grown to show the comment above the new line.
    local height, top = vim.api.nvim_win_get_height(0), vim.fn.line("w0")
    h.input("more")
    local editing = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    h.input("<Esc>")
    local rows = rows_under(buf, 3)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(height == 2 and top == 1, vim.inspect({ height, top }))
    assert(vim.deep_equal(editing, { "Because", "more" }), vim.inspect(editing))
    assert(rows[5] == "Because" and rows[6] == "more", vim.inspect(rows))
end

-- In the edit and the reply, staying there.
function T.esc_in_the_edit_goes_to_normal_mode_keeping_its_draft()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input(" more<Esc>")
    local edit = {
        vim.api.nvim_get_current_win() ~= main,
        vim.api.nvim_get_mode().mode,
        vim.fn.line("."),
    }
    h.input("j")
    h.input("A")
    local reply_win = vim.api.nvim_get_current_win()
    h.input("Half<Esc>")
    local reply = { vim.api.nvim_get_current_win() == reply_win, vim.api.nvim_get_mode().mode }
    local rows, comments = rows_under(buf, 3), stored_comments()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.deep_equal(edit, { true, "n", 1 }), vim.inspect(edit))
    assert(vim.deep_equal(reply, { true, "n" }), vim.inspect(reply))
    assert(
        rows[5] == "Because more" and rows[#rows] == "Half" and comments[2].body == "Because",
        vim.inspect({ rows, comments })
    )
end

-- The session keeps the threads as they load again.
function T.a_saved_edit_is_what_the_next_edit_starts_from()
    local _, main = step_to_own_comment()
    h.input("A")
    h.input(" more<Esc>")
    h.input("<CR>")
    vim.wait(1000, function()
        return stored_comments()[2].body ~= "Because"
    end)
    vim.wait(100)
    h.input("A")
    local editing = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.deep_equal(editing, { "Because more" }), vim.inspect(editing))
end

-- A comment wrapped over rows is edited over them, wrapped at words like the thread.
function T.editing_a_wrapped_comment_wraps_over_its_rows()
    local words = {}
    for i = 1, 60 do
        table.insert(words, ("w%02d"):format(i))
    end
    local body = table.concat(words, " ")
    local buf, main = step_to_own_comment(body)
    local marks = require("review.ui.threads.marks")
    local open = assert(require("review.forge.state").open_thread)
    h.input("A")
    local text = assert(marks.text_of(marks.rail_of(buf, 3, open.thread), 2))
    -- Each word with the space after it.
    local per_row = math.floor(text.width / 4)
    local height, wrapped = vim.api.nvim_win_get_height(0), vim.wo.wrap
    local at_end = vim.fn.col(".") == #body + 1
    h.input("<Esc>")
    -- To the start of the row above the last.
    h.input("gk")
    h.input("g0")
    local col = vim.fn.col(".") - 1
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        wrapped and height == text.rows and text.rows > 2 and at_end,
        vim.inspect({ wrapped, height, text.rows, at_end })
    )
    assert(col == per_row * 4 * (text.rows - 2), vim.inspect({ col, per_row, text.rows }))
end

-- A space filling the last row puts the cursor on a row of its own, which shows rather than scrolling the text off.
function T.typing_to_the_end_of_a_row_shows_the_cursors_row()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    comment(4, "")
    local marks = require("review.ui.threads.marks")
    local open = assert(require("review.forge.state").open_thread)
    local width = marks.text_of(marks.rail_of(buf, 4, open.thread)).width
    h.input("A" .. ("a"):rep(width - 1))
    local before = vim.api.nvim_win_get_height(0)
    h.input(" ")
    local text = assert(marks.text_of(marks.rail_of(buf, 4, open.thread)))
    local height, skipcol = vim.api.nvim_win_get_height(0), vim.fn.winsaveview().skipcol
    vim.cmd.redraw()
    local top, left = unpack(vim.fn.win_screenpos(0))
    local rails = { vim.fn.screenstring(top, left), vim.fn.screenstring(top + 1, left) }
    h.input("<BS>")
    local after = vim.api.nvim_win_get_height(0)
    h.input("<Esc>")
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        before == 1 and height == 2 and text.rows == 2 and skipcol == 0 and after == 1,
        vim.inspect({ before, height, text.rows, skipcol, after })
    )
    local rail = config.options.forge.rail.left
    assert(rails[1] == rail and rails[2] == rail, vim.inspect(rails))
end

-- A after a line filling its last row puts the cursor on a row of its own too, which Esc takes away.
function T.appending_to_a_full_row_shows_the_cursors_row()
    h.repo(h.lines(8), h.edit(h.lines(8), { [3] = "mod 3" }))
    local buf = review({ thread(8, "Other", { id = 8 }) })
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    comment(4, "")
    local marks = require("review.ui.threads.marks")
    local open = assert(require("review.forge.state").open_thread)
    local width = marks.text_of(marks.rail_of(buf, 4, open.thread)).width
    h.input("A" .. ("a"):rep(width) .. "<Esc>")
    local before = vim.api.nvim_win_get_height(0)
    h.input("A")
    local height, skipcol = vim.api.nvim_win_get_height(0), vim.fn.winsaveview().skipcol
    vim.cmd.redraw()
    local top, left = unpack(vim.fn.win_screenpos(0))
    local rails = { vim.fn.screenstring(top, left), vim.fn.screenstring(top + 1, left) }
    h.input("<Esc>")
    local after = vim.api.nvim_win_get_height(0)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        before == 1 and height == 2 and skipcol == 0 and after == 1,
        vim.inspect({ before, height, skipcol, after })
    )
    local rail = config.options.forge.rail.left
    assert(rails[1] == rail and rails[2] == rail, vim.inspect(rails))
end

-- Normal mode changes, like dw and dd, edit it too.
function T.changes_on_your_comment_edit_it()
    local _, main = step_to_own_comment("Because of\nreasons")
    h.input("dw")
    local after_word, mode =
        vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.api.nvim_get_mode().mode
    h.input("j")
    h.input("dd")
    local after_line = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    h.input("<CR>")
    vim.wait(1000, function()
        return stored_comments()[2].body ~= "Because of\nreasons"
    end)
    local comments = stored_comments()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        mode == "n" and vim.deep_equal(after_word, { "of", "reasons" }),
        vim.inspect({ mode, after_word })
    )
    assert(vim.deep_equal(after_line, { "of" }), vim.inspect(after_line))
    assert(comments[2].body == "of", vim.inspect(comments))
end

-- After a change, moving past the comment keeps it as a draft, and moves on in the thread.
function T.moving_past_a_changed_comment_keeps_its_draft()
    local buf, main = step_to_own_comment("Because of")
    local state = require("review.forge.state")
    h.input("dw")
    local editing = state.drafts:draft(state.open_thread.thread, 2)
    h.input("j")
    local after_down = state.open_thread.comment
    local shown = marked(buf)[3]
    h.input("k")
    h.input("x")
    h.input("k")
    local after_up = state.open_thread.comment
    vim.api.nvim_set_current_win(main)
    finish()
    assert(editing == "of", vim.inspect(editing))
    -- On the buttons, then the reviewer's comment.
    assert(after_down == "buttons" and after_up == 1, vim.inspect({ after_down, after_up }))
    assert(shown[#shown] == "of", vim.inspect(shown))
end

-- On someone else's comment, a change does nothing with its motion, like dw or dd.
function T.changes_off_our_comments_keep_the_cursor_in_place()
    local _, main = step_to_own_comment("Because of")
    h.input("k")
    local before = vim.api.nvim_win_get_cursor(0)
    local after = {}
    for _, keys in ipairs({ "dw", "dd", "c$", "d2w", "rx", "dta" }) do
        h.input(keys)
        after[keys] = vim.api.nvim_win_get_cursor(0)
    end
    local open = assert(require("review.forge.state").open_thread)
    local lines, comment = vim.api.nvim_buf_get_lines(0, 0, -1, false), open.comment
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(comment == 1 and vim.deep_equal(lines, { "Why?" }), vim.inspect({ comment, lines }))
    for keys, cursor in pairs(after) do
        assert(vim.deep_equal(cursor, before), keys .. vim.inspect({ cursor, before }))
    end
end

-- The chunk after the rail of each row under the line.
local function marks_after_rail(buf, line)
    return vim.tbl_map(function(chunks)
        for i, chunk in ipairs(chunks) do
            if chunk[1] == config.options.forge.rail.left then
                return chunks[i + 1]
            end
        end
    end, thread_rows(buf, line))
end

-- The rows under the line with the selected icon after the rail.
local function selected_rows(buf, line)
    local rows = {}
    for row, chunk in ipairs(marks_after_rail(buf, line)) do
        if chunk[1] == config.options.forge.selected_icon then
            table.insert(rows, row)
        end
    end
    return rows
end

-- Rows: the reviewer's, then ours from 5, then the reply's on 8. Only in the thread the cursor is in, on what i
-- goes to.
function T.the_editable_text_i_goes_to_has_the_selected_icon_on_its_first_row()
    local buf, main = step_to_own_comment()
    h.input("k")
    local on_comment = selected_rows(buf, 3)
    h.input("j")
    h.input("j")
    h.input("<CR>")
    local on_prompt = selected_rows(buf, 3)
    local chunk = marks_after_rail(buf, 3)[8]
    local prompt_row = rail_row(thread_rows(buf, 3)[8])
    -- Staying while writing.
    h.input("x<Esc>")
    local replying = selected_rows(buf, 3)
    h.input("k")
    h.input("A")
    local editing = selected_rows(buf, 3)
    h.input("<Esc>")
    h.input("q")
    local closed = selected_rows(buf, 3)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.deep_equal(on_comment, { 5 }), vim.inspect(on_comment))
    assert(vim.deep_equal(on_prompt, { 8 }), vim.inspect(on_prompt))
    assert(
        vim.deep_equal(replying, { 8 }) and vim.deep_equal(editing, { 5 }),
        vim.inspect({ replying, editing })
    )
    assert(vim.deep_equal(closed, {}), vim.inspect(closed))
    assert(vim.deep_equal(chunk[2], { "ReviewThread", "ReviewThreadEditable" }), vim.inspect(chunk))
    -- Against the rail, a space before the text.
    local options = config.options.forge
    assert(
        vim.startswith(prompt_row, options.rail.left .. options.selected_icon .. " Reply"),
        vim.inspect(prompt_row)
    )
    local editable_hl = vim.api.nvim_get_hl(0, { name = "ReviewThreadEditable", link = false })
    local added_hl = vim.api.nvim_get_hl(0, { name = "Added", link = false })
    assert(editable_hl.fg == added_hl.fg and editable_hl.bg == nil, vim.inspect(editable_hl))
end

-- Rows: the reviewer's, ours on 5, another of the reviewer's on 8, the reply on 10.
function T.saving_an_emptied_comment_deletes_it()
    local buf, main = step_to_own_comment()
    h.input("dd")
    h.input("<CR>")
    vim.wait(1000, function()
        return #stored_comments() == 1
    end)
    vim.wait(1000, function()
        return not vim.tbl_contains(marked(buf)[3] or {}, "test")
    end)
    local comments, shown = stored_comments(), marked(buf)[3]
    vim.api.nvim_set_current_win(main)
    finish()
    assert(#comments == 1 and comments[1].author == "reviewer", vim.inspect(comments))
    assert(not vim.tbl_contains(shown, "test"), vim.inspect(shown))
end

-- Deleting the only comment deletes the thread, so a reply sent meanwhile starts the thread again instead.
function T.a_reply_while_the_only_comment_is_deleted_starts_a_thread()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf =
        review({ thread(3, "Mine", { comments = { { author = "test", body = "Mine" } } }) }, 300)
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.input("3G")
    h.input("j")
    local messages = notified(function()
        h.input("dd")
        h.input("<CR>")
        h.input("j")
        h.input("A")
        h.input("Again<Esc>")
        h.input("<CR>")
        vim.wait(2000, function()
            return vim.tbl_contains(marked(buf)[3] or {}, "Again")
        end)
        vim.wait(400)
    end)
    local threads, shown = stored_threads(), marked(buf)[3]
    local view = require("review.forge.state").open_thread
    vim.api.nvim_set_current_win(main)
    finish()
    assert(#messages == 0, vim.inspect(messages))
    assert(view and view.thread.id == threads[1].id, vim.inspect(view and view.thread))
    assert(
        #threads == 1
            and threads[1].line == 3
            and #threads[1].comments == 1
            and threads[1].comments[1].body == "Again",
        vim.inspect(threads)
    )
    assert(vim.deep_equal(shown, { "test", "Again" }), vim.inspect(shown))
end

-- Emptied, it shows Deleted in the placeholder's grey italic: at once in the edit, gone when undone, as a draft
-- after moving away, and while it is deleted, spinning on its header.
function T.an_emptied_comment_shows_deleted_while_it_is_deleted()
    local buf, main = step_to_own_comment(nil, nil, 400)
    local function placeholder()
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
            local text = mark[4].virt_text
            if text and text[1][1] == "Deleted" then
                return text[1][2]
            end
        end
    end
    h.input("dd")
    local emptied = placeholder()
    h.input("u")
    local undone = placeholder()
    h.input("dd")
    h.input("j")
    h.input("k")
    local moved, moved_status = marked(buf)[3], status_at(buf, 3, 4)
    local text = vim.tbl_filter(function(chunk)
        return vim.trim(chunk[1]) == "Deleted"
    end, thread_rows(buf, 3)[5])[1]
    h.input("<CR>")
    local sending, status = marked(buf)[3], status_at(buf, 3, 4)
    vim.wait(2000, function()
        return #stored_comments() == 1 and not vim.tbl_contains(marked(buf)[3] or {}, "test")
    end)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(top_group(emptied) == "ReviewThreadPlaceholder", vim.inspect(emptied))
    assert(undone == nil, vim.inspect(undone))
    assert(moved[#moved] == "Deleted", vim.inspect(moved))
    assert(moved_status and moved_status[2] == "ReviewThreadDirty", vim.inspect(moved_status))
    assert(text and top_group(text[2]) == "ReviewThreadPlaceholder", vim.inspect(text))
    local hl = vim.api.nvim_get_hl(0, { name = "ReviewThreadPlaceholder" })
    assert(hl.link == "Comment", vim.inspect(hl))
    assert(sending[#sending] == "Deleted" and sending[#sending - 1] == "test", vim.inspect(sending))
    assert(status and status[2] == "ReviewThreadSending", vim.inspect(status))
end

-- Like leaving it another way.
function T.hiding_threads_while_editing_keeps_the_draft()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input(" more")
    require("review").toggle_threads()
    vim.cmd.stopinsert()
    require("review").toggle_threads()
    local rows = rows_under(buf, 3)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(rows[5] == "Because more", vim.inspect(rows))
end

-- The drafts of comments after it move up with them.
function T.deleting_a_comment_keeps_the_drafts_of_those_after_it()
    local buf, main = step_to_own_comment(nil, { { author = "test", body = "Later" } })
    h.input("j")
    h.input("A")
    h.input(" more<Esc>")
    h.input("k")
    h.input("dd")
    h.input("<CR>")
    vim.wait(1000, function()
        return #stored_comments() == 2
    end)
    -- Shown as Deleted while sending, so until loaded without it.
    vim.wait(1000, function()
        local rows = marked(buf)[3] or {}
        return not vim.tbl_contains(rows, "Because") and not vim.tbl_contains(rows, "Deleted")
    end)
    local shown = marked(buf)[3]
    local drafts = forge().drafts:edits(require("review.forge.state").open_thread.thread)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(shown[#shown] == "Later more", vim.inspect(shown))
    assert(vim.deep_equal(drafts, { [2] = "Later more" }), vim.inspect(drafts))
end

-- Quietly, as warnings for it get in the way.
function T.changing_someone_elses_comment_does_nothing()
    local buf, main = step_to_own_comment()
    h.input("k")
    local messages = notified(function()
        h.input("dd")
    end)
    local stayed, rows =
        vim.api.nvim_get_current_win() ~= main and not vim.bo.modifiable, rows_under(buf, 3)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(stayed and rows[2] == "Why?", vim.inspect(rows))
    assert(#messages == 0, vim.inspect(messages))
end

-- Undo

-- On our comment, u and Ctrl-r go through its changes, as drafts.
function T.u_on_a_comment_undoes_its_changes()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input(" more<Esc>")
    h.input("A")
    h.input(" again<Esc>")
    local function shown()
        return rows_under(buf, 3)[5], (status_at(buf, 3, 4) or {})[1]
    end
    h.input("u")
    local once, once_status = shown()
    h.input("u")
    local twice, twice_status = shown()
    h.input("<C-r>")
    local redone, redone_status = shown()
    local stored, in_view = stored_comments()[2].body, vim.api.nvim_get_current_win() ~= main
    vim.api.nvim_set_current_win(main)
    finish()
    local options = config.options.forge
    assert(
        once == "Because more" and once_status == options.dirty_icon,
        vim.inspect({ once, once_status })
    )
    assert(twice == "Because" and twice_status == nil, vim.inspect({ twice, twice_status }))
    assert(
        redone == "Because more" and redone_status == options.dirty_icon,
        vim.inspect({ redone, redone_status })
    )
    assert(stored == "Because" and in_view, vim.inspect({ stored, in_view }))
end

-- The saved text comes back as a draft, to save again, the forge unchanged.
function T.u_after_saving_an_edit_brings_back_the_text_before_as_a_draft()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input(" more<Esc>")
    h.input("<CR>")
    -- Until sent, as the comment is read-only while sending.
    vim.wait(1000, function()
        return stored_comments()[2].body == "Because more"
            and rows_under(buf, 3)[5] == "Because more"
            and vim.bo.modifiable
    end)
    h.input("u")
    local row, status, stored =
        rows_under(buf, 3)[5], (status_at(buf, 3, 4) or {})[1], stored_comments()[2].body
    h.input("A")
    local editing = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        row == "Because" and status == config.options.forge.dirty_icon,
        vim.inspect({ row, status })
    )
    assert(
        stored == "Because more" and vim.deep_equal(editing, { "Because" }),
        vim.inspect({ stored, editing })
    )
end

function T.u_on_the_prompt_undoes_the_reply_draft()
    local buf, main = step_to_own_comment()
    h.input("j")
    h.input("A")
    h.input("Half<Esc>")
    h.input("u")
    local rows = rows_under(buf, 3)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(rows[#rows] == "Reply", vim.inspect(rows))
end

-- Like in code, as its first text is no change to undo.
function T.u_with_nothing_to_undo_keeps_the_comment()
    local buf, main = step_to_own_comment()
    h.input("u")
    h.input("<C-r>")
    local lines, rows = vim.api.nvim_buf_get_lines(0, 0, -1, false), rows_under(buf, 3)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        vim.deep_equal(lines, { "Because" }) and rows[5] == "Because",
        vim.inspect({ lines, rows })
    )
end

function T.i_goes_to_the_nearest_editable_text()
    local _, main = step_to_own_comment(nil, { { author = "reviewer", body = "No" } })
    h.input("k")
    h.input("i")
    local from_above = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    h.input("<Esc>")
    h.input("j")
    h.input("i")
    local from_below = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.deep_equal(from_above, { "Because" }), vim.inspect(from_above))
    assert(vim.deep_equal(from_below, { "" }), vim.inspect(from_below))
end

-- Like with the cursor on its line, so A goes to its end and I to its start, from above or below.
function T.a_and_i_act_on_the_nearest_editable_line_as_if_on_it()
    local _, main = step_to_own_comment(nil, { { author = "reviewer", body = "No" } })
    local function typed(movement, key)
        h.input(movement)
        h.input(key)
        h.input("!")
        local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
        h.input("<Esc>")
        return lines
    end
    local appended, inserted = typed("k", "A"), typed("k", "I")
    vim.api.nvim_set_current_win(main)
    finish()
    assert(vim.deep_equal(appended, { "Because!" }), vim.inspect(appended))
    assert(vim.deep_equal(inserted, { "!Because!" }), vim.inspect(inserted))
end

-- As their status says they are drafts. Only the Reply placeholder is grey.
function T.drafts_are_in_the_text_colour()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input(" more<Esc>")
    h.input("j")
    h.input("A")
    h.input("Half<Esc>")
    local chunks = thread_rows(buf, 3)
    local function text_group(row, text)
        for _, chunk in ipairs(chunks[row]) do
            if vim.startswith(chunk[1], text) then
                return chunk[2]
            end
        end
    end
    local edit_group, reply_group = text_group(5, "Because more"), text_group(8, "Half")
    h.input("k")
    h.input("A")
    local reopened = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        edit_group == "ReviewThreadText" and reply_group == "ReviewThreadText",
        vim.inspect({ edit_group, reply_group })
    )
    assert(vim.deep_equal(reopened, { "Because more" }), vim.inspect(reopened))
end

-- As soon as the reply or the edit changes, on it, and gone again when undone.
function T.a_comment_is_dirty_while_writing_a_change()
    local buf, main = step_to_own_comment()
    local dirty = config.options.forge.dirty_icon
    h.input("A")
    local opened = status_at(buf, 3, 4)
    h.input(" more")
    local edited = (status_at(buf, 3, 4) or {})[1]
    h.input("<BS><BS><BS><BS><BS>")
    local undone = status_at(buf, 3, 4)
    h.input("<Esc>")
    h.input("j")
    h.input("A")
    h.input("Hi")
    local replying, comment_after = (status_at(buf, 3, 7) or {})[1], status_at(buf, 3, 4)
    -- Also with another draft in the thread, so unsynced already.
    h.input("<Esc>")
    h.input("k")
    h.input("A")
    h.input(" more")
    local with_draft = (status_at(buf, 3, 4) or {})[1]
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        opened == nil and undone == nil and comment_after == nil,
        vim.inspect({ opened, undone, comment_after })
    )
    assert(
        edited == dirty and replying == dirty and with_draft == dirty,
        vim.inspect({ edited, replying, with_draft })
    )
end

-- Saving an edit spins on the comment, not the reply.
function T.an_edit_spins_on_its_comment_while_it_is_saved()
    local buf, main = step_to_own_comment(nil, nil, 400)
    h.input("A")
    h.input(" more<Esc>")
    h.input("<CR>")
    local comment, prompt = status_at(buf, 3, 4), status_at(buf, 3, 7)
    vim.wait(2000, function()
        return stored_comments()[2].body == "Because more" and status_at(buf, 3, 4) == nil
    end)
    local after = status_at(buf, 3, 4)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        comment and comment[2] == "ReviewThreadSending" and prompt == nil,
        vim.inspect({ comment, prompt })
    )
    assert(after == nil, vim.inspect(after))
end

-- Like Esc after leaving a reply, which stays in the thread.
function T.esc_in_a_thread_stays_there()
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    local view = vim.api.nvim_get_current_win()
    h.input("<Esc>")
    local stayed, row, last_row =
        vim.api.nvim_get_current_win() == view, vim.fn.line("."), vim.fn.line("$")
    vim.api.nvim_set_current_win(main)
    finish()
    assert(stayed and row == last_row, vim.inspect({ stayed, row, last_row }))
end

-- With the cursor in the thread too, until loaded again with what was sent rather than pausing on a frame while
-- it loads.
function T.the_thread_spins_while_sending_from_inside_it()
    local buf, main = review_to_step(400)
    local integration = assert(require("review.forge.state").integration)
    local load_threads = integration.threads
    integration.threads = function(self, ...)
        local args = { ... }
        vim.defer_fn(function()
            load_threads(self, unpack(args))
        end, 500)
    end
    h.input("3G")
    h.input("j")
    h.input("i")
    h.input("Sent<Esc>")
    h.input("<CR>")
    local in_view = vim.api.nvim_get_current_win() ~= main
    -- The reply's header, under the comment and a blank row.
    local frames = next_frames(buf, 3, 4)
    local function reply_status()
        return status_at(buf, 3, #rows_under(buf, 3) - 1) or {}
    end
    vim.wait(1000, function()
        return #stored_comments() == 2
    end)
    vim.wait(50)
    local first = reply_status()
    vim.wait(250)
    local later = reply_status()
    vim.wait(2000, function()
        return vim.tbl_contains(marked(buf)[3] or {}, "Sent") and reply_status()[1] == nil
    end)
    local rows = rows_under(buf, 3)
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        in_view and frames[1] and frames[2] and frames[1] ~= frames[2],
        vim.inspect({ in_view, frames })
    )
    assert(
        first[2] == "ReviewThreadSending"
            and later[2] == "ReviewThreadSending"
            and first[1] ~= later[1],
        vim.inspect({ first, later })
    )
    assert(rows[#rows] == "Reply" and vim.tbl_contains(rows, "Sent"), vim.inspect(rows))
end

-- Dirty while typing them, but spaces alone are not saved, as forges drop them, Enter dropping them instead, and are no
-- reply, so Enter posts nothing, the reply back to its placeholder.
function T.only_spaces_are_dirty_but_not_sent()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input("   ")
    local editing = status_at(buf, 3, 4)
    h.input("<Esc>")
    h.input("<CR>")
    vim.wait(200)
    local edited, stored = status_at(buf, 3, 4), stored_comments()[2].body
    h.input("j")
    h.input("i")
    h.input("   ")
    -- On the reply's header, above its text.
    local replying = status_at(buf, 3, #rows_under(buf, 3) - 1)
    h.input("<Esc>")
    h.input("<CR>")
    vim.wait(200)
    local rows, comments = rows_under(buf, 3), stored_comments()
    local replied, in_view = status_at(buf, 3, #rows - 1), vim.api.nvim_get_current_win() ~= main
    vim.api.nvim_set_current_win(main)
    finish()
    for _, typing in ipairs({ editing, replying }) do
        assert(typing and typing[2] == "ReviewThreadDirty", vim.inspect({ editing, replying }))
    end
    assert(edited == nil and replied == nil and in_view, vim.inspect({ edited, replied, in_view }))
    assert(stored == "Because", stored)
    assert(rows[#rows] == "Reply" and #comments == 2, vim.inspect({ rows, comments }))
end

-- Past our comment onto the buttons, where i opens the reply.
function T.j_from_a_comment_goes_past_the_blank_row_to_the_reply()
    local buf, main = step_to_own_comment()
    h.input("j")
    local comment = require("review.forge.state").open_thread.comment
    h.input("i")
    local selected = selected_rows(buf, 3)
    local editing = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        comment == "buttons" and vim.deep_equal(selected, { 8 }),
        vim.inspect({ comment, selected })
    )
    assert(vim.deep_equal(editing, { "" }), vim.inspect(editing))
end

-- Enter in normal mode sends the draft of the section the cursor is in.
function T.enter_in_a_thread_sends_the_sections_draft()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input(" more<Esc>")
    h.input("j")
    h.input("A")
    h.input("Thanks<Esc>")
    h.input("<CR>")
    vim.wait(1000, function()
        return #stored_comments() == 3
    end)
    local after_reply = stored_comments()
    -- Past the reply, now a comment.
    vim.wait(1000, function()
        return #require("review.forge.state").open_thread.thread.comments == 3
    end)
    h.input("k")
    h.input("k")
    h.input("<CR>")
    vim.wait(1000, function()
        return stored_comments()[2].body == "Because more"
    end)
    vim.wait(1000, function()
        return status_at(buf, 3, 4) == nil
    end)
    local comments, status, in_view =
        stored_comments(), status_at(buf, 3, 4), vim.api.nvim_get_current_win() ~= main
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        #after_reply == 3 and after_reply[3].body == "Thanks" and after_reply[2].body == "Because",
        vim.inspect(after_reply)
    )
    assert(
        comments[2].body == "Because more" and status == nil and in_view,
        vim.inspect({ comments, status, in_view })
    )
end

-- Without a draft there is nothing to send, so it stays.
function T.enter_in_a_thread_without_a_draft_does_nothing()
    local buf, main = step_to_own_comment()
    local row = vim.fn.line(".")
    local messages = notified(function()
        h.input("<CR>")
    end)
    vim.wait(100)
    local after, comments, in_view =
        vim.fn.line("."), stored_comments(), vim.api.nvim_get_current_win() ~= main
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        after == row and in_view and #comments == 2 and #messages == 0,
        vim.inspect({ row, after, comments, messages })
    )
end

-- The character under the cursor.
local function under_cursor()
    return vim.fn.strcharpart(vim.api.nvim_get_current_line(), vim.fn.charcol(".") - 1, 1)
end

-- Like Esc in code, which stops at the start of the line rather than past the text onto the rail, and on the last
-- character typed. Leaving and coming back does not walk it left, by Esc or by Enter after it.
function T.leaving_an_edit_keeps_the_cursor_on_the_text()
    local _, main = step_to_own_comment()
    h.input("I")
    h.input("<Esc>")
    local unders = { under_cursor() }
    for _, leave in ipairs({ "<Esc>", "<Esc>", "<Esc><CR>", "<Esc><CR>" }) do
        h.input("A")
        h.input(leave)
        unders[#unders + 1] = under_cursor()
    end
    h.input("j")
    h.input("i")
    h.input("Hello<Esc>")
    local row = vim.fn.line(".")
    unders[#unders + 1] = under_cursor()
    vim.api.nvim_set_current_win(main)
    finish()
    assert(row == 1, row)
    assert(vim.deep_equal(unders, { "B", "e", "e", "e", "e", "o" }), vim.inspect(unders))
end

function T.q_in_a_thread_goes_back_to_its_line()
    local _, main = review_to_step()
    h.input("3G")
    h.input("j")
    h.input("q")
    local back, line = vim.api.nvim_get_current_win() == main, vim.fn.line(".")
    finish()
    assert(back and line == 3, vim.inspect({ back, line }))
end

-- A git change can reload the file with lines added above, which moves the thread the edit is open on.
function T.an_edit_follows_its_thread_when_the_file_reloads()
    local buf, main = step_to_own_comment()
    h.input("A")
    h.input(" mo")
    h.write("file.txt", h.edit(h.lines(5), { [3] = "mod 3", [1] = { "new 0", "line 1" } }))
    h.git("commit", "-qam", "more")
    vim.api.nvim_buf_call(buf, function()
        vim.cmd("checktime")
    end)
    require("review").refresh():wait()
    vim.cmd.redraw()
    -- The text's row: under the line, the empty first row, the reviewer's comment, a blank row and ours' header.
    local float_top, text_top =
        vim.fn.win_screenpos(0)[1], vim.fn.screenpos(main, 4, 1).row + 6 + border_rows("top")
    h.input("re")
    h.input("<Esc>")
    local back_in = require("review.forge.state").open_thread ~= nil
    local shown = marked(buf)[4]
    vim.api.nvim_set_current_win(main)
    finish()
    assert(float_top == text_top, vim.inspect({ float_top, text_top }))
    assert(back_in, "not back in the thread")
    assert(vim.tbl_contains(shown or {}, "Because more"), vim.inspect(shown))
end

function T.buttons_open_reply_and_collapse_when_empty()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3", [4] = "mod 4" }))
    local buf = review({
        thread(3, "Why?"),
        thread(4, "Draft", { id = 4, draft = true }),
    })
    local marks = require("review.ui.threads.marks")
    local state = require("review.forge.state")
    local main = vim.fn.win_findbuf(buf)[1]
    local function bottom_chunks(line)
        local rail = marks.rails_on(buf, line)[1]
        return h.marks(buf, "review_threads", line, line)[1][4].virt_lines[rail.buttons.row]
    end
    local closed_rail = marks.rails_on(buf, 3)[1]
    local closed_vlines = h.marks(buf, "review_threads", 3, 3)[1][4].virt_lines
    local closed_prompt = closed_rail.prompt
    local closed_text = row_text(bottom_chunks(3))
    local blank_above_1 = row_text(closed_vlines[closed_rail.buttons.row - 2])
    local blank_above_2 = row_text(closed_vlines[closed_rail.buttons.row - 1])
    local blank_below = row_text(closed_vlines[closed_rail.buttons.row + 1])
    local draft_text = row_text(bottom_chunks(4))
    vim.api.nvim_set_current_win(main)
    h.input("3G")
    h.input("j")
    local indicator_from_comment = vim.iter(bottom_chunks(3)):any(function(chunk)
        return chunk[1] == config.options.forge.selected_icon
    end)
    h.input("j")
    local on_reply = state.open_thread.button
    local buttons_hidden = vim.api.nvim_win_get_config(state.open_thread.winid).hide
    h.input("l")
    local on_resolve = state.open_thread.button
    h.input("h")
    local back_reply = state.open_thread.button
    local hls, has_selected_icon = {}, false
    for _, chunk in ipairs(bottom_chunks(3)) do
        if chunk[1] == " Reply " or chunk[1] == " Resolve " then
            hls[chunk[1]] = chunk[2]
        elseif chunk[1] == config.options.forge.selected_icon then
            has_selected_icon = true
        end
    end
    h.input("<CR>")
    local opened_mode = vim.api.nvim_get_mode().mode
    local opened_comment = state.open_thread.comment
    local opened_rail = marks.rails_on(buf, 3)[1]
    local opened_buttons = opened_rail.buttons
    local steady_height = opened_rail.rows == closed_rail.rows
    h.input("<Esc>")
    local back_to_buttons = state.open_thread.comment == "buttons"
        and state.open_thread.button == "reply"
    local collapsed_prompt = marks.rails_on(buf, 3)[1].prompt
    vim.api.nvim_set_current_win(main)
    reply(3, "Drafting")
    h.press("q")
    local with_draft_buttons = marks.rails_on(buf, 3)[1].buttons
    local with_draft_prompt = marks.rails_on(buf, 3)[1].prompt ~= nil
    finish()
    assert(closed_prompt == nil and closed_text == "Reply   Resolve", closed_text)
    assert(
        blank_above_1 == "" and blank_above_2 == "" and blank_below == "",
        vim.inspect({ blank_above_1, blank_above_2, blank_below })
    )
    assert(draft_text == "Reply", draft_text)
    assert(
        buttons_hidden and on_reply == "reply" and on_resolve == "resolve" and back_reply == "reply",
        vim.inspect({ buttons_hidden, on_reply, on_resolve, back_reply })
    )
    assert(
        indicator_from_comment
            and has_selected_icon
            and hls[" Reply "] == "ReviewThreadButtonSelected"
            and hls[" Resolve "] == "ReviewThreadButton",
        vim.inspect({ indicator_from_comment, has_selected_icon, hls })
    )
    assert(
        opened_mode == "i"
            and opened_comment == nil
            and opened_buttons == nil
            and steady_height
            and back_to_buttons
            and collapsed_prompt == nil,
        vim.inspect({
            opened_mode,
            opened_comment,
            opened_buttons,
            steady_height,
            back_to_buttons,
            collapsed_prompt,
        })
    )
    assert(
        with_draft_prompt and with_draft_buttons == nil,
        vim.inspect({ with_draft_prompt, with_draft_buttons })
    )
end

function T.resolve_button_toggles_resolved_on_the_forge()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") })
    local state = require("review.forge.state")
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.input("3G")
    h.input("j")
    h.input("j")
    h.input("l")
    h.input("<CR>")
    vim.wait(1000, function()
        return stored_threads()[1].resolved == true and state.open_counts["file.txt"] == nil
    end)
    local resolved_line = vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]
    local resolved_stored = stored_threads()[1].resolved
    local count_when_resolved = state.open_counts["file.txt"]
    h.input("<CR>")
    vim.wait(1000, function()
        return stored_threads()[1].resolved == false and state.open_counts["file.txt"] == 1
    end)
    local unresolved_line = vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]
    local unresolved_stored = stored_threads()[1].resolved
    local count_when_open = state.open_counts["file.txt"]
    vim.api.nvim_set_current_win(main)
    finish()
    assert(
        resolved_stored and count_when_resolved == nil and resolved_line == " Reply   Unresolve ",
        vim.inspect({ resolved_stored, count_when_resolved, resolved_line })
    )
    assert(
        not unresolved_stored and count_when_open == 1 and unresolved_line == " Reply   Resolve ",
        vim.inspect({ unresolved_stored, count_when_open, unresolved_line })
    )
end

-- Spinning right of the buttons while it resolves, rather than in a progress message.
function T.resolving_spins_right_of_the_buttons()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") }, 300)
    local state = require("review.forge.state")
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.input("3G")
    h.input("j")
    h.input("j")
    h.input("l")
    local spinning, drawn
    local messages = notified(function()
        h.input("<CR>")
        h.flush()
        spinning = vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]
        drawn = vim.iter(thread_rows(buf, 3)):any(function(row)
            return vim.iter(row):any(function(chunk)
                return chunk[2] == "ReviewThreadSending"
            end)
        end)
        vim.wait(1000, function()
            return not state.drafts:sending_in({ id = 3 })
        end)
    end)
    local done = vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]
    vim.api.nvim_set_current_win(main)
    local frames = require("shared").options.spinner.frames
    finish()
    assert(#messages == 0, vim.inspect(messages))
    assert(
        spinning == " Reply   Resolve  " .. frames[1] and drawn,
        vim.inspect({ spinning, drawn })
    )
    assert(done == " Reply   Unresolve ", done)
end

function T.enter_while_resolving_sends_once()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    local buf = review({ thread(3, "Why?") }, 200)
    local state = require("review.forge.state")
    local integration = assert(state.integration)
    local calls, resolve = 0, integration.resolve
    integration.resolve = function(self, ...)
        calls = calls + 1
        return resolve(self, ...)
    end
    local main = vim.fn.win_findbuf(buf)[1]
    vim.api.nvim_set_current_win(main)
    h.input("3G")
    h.input("j")
    h.input("j")
    h.input("l")
    h.input("<CR>")
    h.input("<CR>")
    h.input("<CR>")
    vim.wait(1000, function()
        return stored_threads()[1].resolved == true and not state.drafts:sending_in({ id = 3 })
    end)
    vim.wait(300)
    local resolved = stored_threads()[1].resolved
    vim.api.nvim_set_current_win(main)
    finish()
    assert(calls == 1 and resolved == true, vim.inspect({ calls, resolved }))
end

function T.glab_and_gh_resolve_call_their_endpoints()
    local Glab = require("review.forge.integrations.glab")
    local Gh = require("review.forge.integrations.gh")
    local commands = {}
    local glab = Glab.new({}) --[[@as review.Glab]]
    glab.merge = { iid = 7 }
    glab.run = function(_, cmd, cb)
        table.insert(commands, cmd)
        cb(true)
    end
    local glab_ok
    -- A thread with only the ids it sends.
    ---@diagnostic disable-next-line: missing-fields
    glab:resolve({ id = "disc1" }, true, function(ok)
        glab_ok = ok
    end)
    local gh = Gh.new({})
    gh.run = function(_, cmd, cb)
        table.insert(commands, cmd)
        cb({ data = {} })
    end
    local gh_ok
    ---@diagnostic disable-next-line: missing-fields
    gh:resolve({ node_id = "PRRT_1" }, true, function(ok)
        gh_ok = ok
    end)
    ---@diagnostic disable-next-line: missing-fields
    gh:resolve({ node_id = "PRRT_1" }, false, function() end)
    assert(glab_ok and gh_ok)
    assert(
        vim.deep_equal(commands[1], {
            "glab",
            "api",
            "-X",
            "PUT",
            "projects/:id/merge_requests/7/discussions/disc1",
            "-F",
            "resolved=true",
        }),
        vim.inspect(commands[1])
    )
    assert(
        commands[2][5]:find("resolveReviewThread", 1, true) and commands[2][7] == "thread=PRRT_1",
        vim.inspect(commands[2])
    )
    assert(
        commands[3][5]:find("unresolveReviewThread", 1, true) and commands[3][7] == "thread=PRRT_1",
        vim.inspect(commands[3])
    )
end

function T.approve_approves_the_pull_request()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    local git_dir = vim.trim(h.git("rev-parse", "--absolute-git-dir"))
    local function request()
        return Mock.read(git_dir .. "/review/mock-forge.json").requests[1]
    end
    require("review").approve("LGTM")
    vim.wait(1000, function()
        return request().approved == true
    end)
    local stored = request()
    local panel = require("review.ui.panel")
    local bar_approved = panel.winbar()
    finish()
    local icon = config.options.forge.approved_icon
    assert(stored.approved == true and stored.approval_body == "LGTM", vim.inspect(stored))
    assert(vim.endswith(bar_approved, " %#ReviewPanelApproved#" .. icon .. "%* "), bar_approved)
end

function T.winbar_shows_approved_icon_only_when_approved_by_us()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    review({ thread(3, "Why?") })
    local panel = require("review.ui.panel")
    local before = panel.winbar()
    finish()
    local unapproved = config.options.forge.unapproved_icon
    assert(before:find("%#ReviewPanelUnapproved#" .. unapproved .. "%*", 1, true), before)
    assert(not before:find(config.options.forge.approved_icon, 1, true), before)

    local Glab = require("review.forge.integrations.glab")
    local Gh = require("review.forge.integrations.gh")
    local glab_states = {}
    for _, approver in ipairs({ "other", "me" }) do
        local glab = Glab.new({})
        glab.run = function(_, cmd, cb)
            local ep = cmd[3]
            if ep == "user" then
                cb({ username = "me" })
            elseif ep:find("merge_requests%?", 1) then
                cb({ { iid = 7 } })
            elseif ep:find("/approvals$", 1) then
                cb({ approved = true, approved_by = { { user = { username = approver } } } })
            else
                cb({})
            end
        end
        glab:threads("br", "dev", function() end)
        table.insert(glab_states, glab.approved)
    end
    local gh_states = {}
    for _, author in ipairs({ "other", "me" }) do
        local gh = Gh.new({})
        gh.run = function(_, _, cb)
            cb({
                data = {
                    viewer = { login = "me" },
                    repository = {
                        pullRequests = {
                            nodes = {
                                {
                                    id = "PR_1",
                                    number = 1,
                                    headRefOid = "abc",
                                    latestReviews = {
                                        nodes = {
                                            { author = { login = author }, state = "APPROVED" },
                                        },
                                    },
                                    reviewThreads = { nodes = {} },
                                },
                            },
                        },
                    },
                },
            })
        end
        gh:threads("br", "dev", function() end)
        table.insert(gh_states, gh.approved)
    end
    assert(vim.deep_equal(glab_states, { false, true }), vim.inspect(glab_states))
    assert(vim.deep_equal(gh_states, { false, true }), vim.inspect(gh_states))
end

function T.glab_and_gh_approve_call_their_endpoints()
    local Glab = require("review.forge.integrations.glab")
    local Gh = require("review.forge.integrations.gh")
    local commands = {}
    local glab = Glab.new({}) --[[@as review.Glab]]
    glab.merge = { iid = 7 }
    glab.run = function(_, cmd, cb)
        table.insert(commands, cmd)
        cb(true)
    end
    local glab_ok
    glab:approve("", function(ok)
        glab_ok = ok
    end)
    glab:approve("LGTM", function() end)
    local gh = Gh.new({}) --[[@as review.Gh]]
    gh.pull = { id = "PR_1", number = 1, head = "abc" }
    gh.run = function(_, cmd, cb)
        table.insert(commands, cmd)
        if cmd[5]:find("reviews(", 1, true) then
            cb({ data = { node = { reviews = { nodes = {} } } } })
        else
            cb({ data = {} })
        end
    end
    local gh_ok
    gh:approve("LGTM", function(ok)
        gh_ok = ok
    end)
    assert(glab_ok and gh_ok)
    assert(
        vim.deep_equal(
            commands[1],
            { "glab", "api", "-X", "POST", "projects/:id/merge_requests/7/approve" }
        ),
        vim.inspect(commands[1])
    )
    assert(
        vim.deep_equal(commands[2], {
            "glab",
            "api",
            "-X",
            "POST",
            "projects/:id/merge_requests/7/notes",
            "-f",
            "body=LGTM",
        })
            and vim.deep_equal(
                commands[3],
                { "glab", "api", "-X", "POST", "projects/:id/merge_requests/7/approve" }
            ),
        vim.inspect({ commands[2], commands[3] })
    )
    assert(
        commands[5][5]:find("addPullRequestReview", 1, true)
            and commands[5][5]:find("event: APPROVE", 1, true)
            and commands[5][7] == "pull=PR_1"
            and commands[5][9] == "body=LGTM",
        vim.inspect(commands[5])
    )
end

return T
