-- The side panel of files to review: its rows, window, keymaps and drawing.
local config = require("review.config")
local deleted = require("review.ui.deleted")
local render = require("review.ui.render")
local session = require("review.session")

local M = {}

local rows_namespace = vim.api.nvim_create_namespace("review_panel")
local done_namespace = vim.api.nvim_create_namespace("review_panel_done")
-- Own namespace, so selecting another file only moves it.
local selected_namespace = vim.api.nvim_create_namespace("review_panel_selected")
-- Fills up as the review progresses.
local PROGRESS = { "󰪞", "󰪟", "󰪠", "󰪡", "󰪢", "󰪣", "󰪤" }
local EMPTY = "󰝦"
local FULL = "󰪥"
local ICON = ""

local bufnr, winid
-- The file last opened, and whether it is opening, as a link opens as its target's buffer.
local selected_repo_path, opening
-- The panel's view before another buffer replaced it.
local saved_view
-- As last drawn.
local rows = {}

local window_options = {
    number = true,
    relativenumber = false,
    cursorline = false,
    wrap = false,
    list = false,
    spell = false,
    winfixwidth = true,
    signcolumn = "no",
    statuscolumn = " %=%{%v:lua.require'review.ui.panel'.number()%}%#WinSeparator# ",
    winbar = " " .. ICON .. " %{%v:lua.require'review.ui.panel'.winbar()%}",
}

function M.is_open()
    return winid ~= nil
        and vim.api.nvim_win_is_valid(winid)
        and vim.api.nvim_win_get_buf(winid) == bufnr
end

function M.is_here()
    return M.is_open() and vim.api.nvim_win_get_tabpage(winid) == vim.api.nvim_get_current_tabpage()
end

-- Rows

local FOLDER = ""
local LINK_DIR = "\u{eaed}"
local LINK_FILE = "\u{eaee}"
local DONE = "󰄴"

-- How each file is shown, by path and where it links to. Reset when the grouping depth changes.
local layouts, layouts_depth = {}, nil

local function layout(file)
    if layouts_depth ~= config.options.depth then
        layouts, layouts_depth = {}, config.options.depth
    end
    local path = file.path
    local key = file.link and path .. "\0" .. file.link or path
    if not layouts[key] then
        local dirs = vim.split(vim.fs.dirname(path), "/", { plain = true })
        local name = vim.fn.fnamemodify(path, ":t")
        local icon, icon_hl = require("nvim-web-devicons").get_icon(name, nil, { default = true })
        if file.links_to_dir then
            icon, icon_hl = LINK_DIR, "ReviewPanelDir"
        elseif file.link then
            icon = LINK_FILE
        end
        layouts[key] = {
            dir = dirs[1] == "." and ""
                or table.concat(dirs, "/", 1, math.min(config.options.depth, #dirs)),
            text = icon .. " " .. name .. (file.link and " -> " .. file.link or ""),
            icon_end = #icon,
            icon_hl = icon_hl,
        }
    end
    return layouts[key]
end

-- Pending files by directory, and the directories sorted.
local function group_by_dir(files)
    local by_dir, dirs = {}, {}
    for _, file in ipairs(files) do
        if file:needs_review() then
            local dir = layout(file).dir
            if not by_dir[dir] then
                by_dir[dir] = {}
                table.insert(dirs, dir)
            end
            table.insert(by_dir[dir], file)
        end
    end
    table.sort(dirs)
    return by_dir, dirs
end

-- The unresolved threads, without loading threads when they are off, then "+added -removed", as chunks.
local function count_chunks(file)
    local chunks = {}
    local forge = package.loaded["review.forge"]
    local open_threads = forge and forge.open_counts[file.repo_path]
    if open_threads then
        local icon = config.options.forge.thread_icon
        table.insert(
            chunks,
            { (icon ~= "" and icon .. " " or "") .. open_threads .. " ", "ReviewPanelThreads" }
        )
    end
    local lines_added, lines_removed = file:counts_to_show()
    for _, count in ipairs({
        { lines_added, "+", "ReviewPanelAdded" },
        { lines_removed, "-", "ReviewPanelRemoved" },
    }) do
        local number, sign, group = count[1], count[2], count[3]
        if (number or 0) > 0 then
            table.insert(chunks, { sign .. number .. " ", group })
        end
    end
    return chunks
end

-- A row's extmarks as { col, opts }: icon highlight, dot, directory header, strikethrough and counts.
local function extmarks(file, text, header)
    local file_layout = layout(file)
    local dot = file:changed_after_review() and "ReviewChanged" or file:is_unseen() and "ReviewNew"
    local found = {
        {
            0,
            {
                end_col = file_layout.icon_end,
                hl_group = file_layout.icon_hl,
                virt_text = dot and { { " ●", dot } } or nil,
                -- Over the selected file's line highlight.
                hl_mode = "combine",
                virt_lines = header
                        and {
                            {
                                {
                                    " " .. FOLDER .. (header ~= "" and " " .. header or ""),
                                    "ReviewPanelDir",
                                },
                            },
                        }
                    or nil,
                virt_lines_above = true,
                virt_lines_leftcol = true,
            },
        },
    }
    if file.is_deleted then
        table.insert(
            found,
            { file_layout.icon_end + 1, { end_col = #text, hl_group = "ReviewPanelDeleted" } }
        )
    end
    local counts = count_chunks(file)
    if #counts > 0 then
        table.insert(
            found,
            { 0, { virt_text = counts, virt_text_pos = "right_align", hl_mode = "combine" } }
        )
    end
    return found
end

-- Rows of files to review: { file, text, header, ends_group, extmarks }. Header is the directory, on a group's first.
local function build_rows(files)
    local by_dir, dirs = group_by_dir(files)
    local rows = {}
    for _, dir in ipairs(dirs) do
        for i, file in ipairs(by_dir[dir]) do
            table.insert(
                rows,
                { file = file, text = layout(file).text, header = i == 1 and dir or nil }
            )
        end
        rows[#rows].ends_group = true
    end
    if config.options.view == "since_review" then
        session.count_lines_since_review(vim.tbl_map(function(row)
            return row.file
        end, rows))
    end
    for _, row in ipairs(rows) do
        row.extmarks = extmarks(row.file, row.text, row.header)
    end
    return rows
end

-- The done message as virtual lines, centered in the window.
local function done_lines(reviewed_count, width, height)
    local undo = config.options.keymaps.undo
    local message = { { DONE, "ReviewSignAdd" } }
    if reviewed_count == 0 then
        table.insert(message, { "Nothing to review", "Comment" })
    else
        table.insert(message, { "Review complete", "Normal" })
        table.insert(message, {
            ("%d file%s reviewed"):format(reviewed_count, reviewed_count == 1 and "" or "s"),
            "Comment",
        })
        if undo then
            vim.list_extend(message, { { "", "Comment" }, { undo .. " to undo", "Comment" } })
        end
    end
    -- The empty buffer line takes the first row.
    local lines = {}
    for _ = 1, math.floor((height - #message) / 2) - 1 do
        table.insert(lines, { { "", "Normal" } })
    end
    for _, chunk in ipairs(message) do
        local padding = math.max(math.floor((width - vim.fn.strdisplaywidth(chunk[1])) / 2), 0)
        -- Own chunk, so it does not get the text's background.
        table.insert(lines, { { string.rep(" ", padding), "Normal" }, chunk })
    end
    return lines
end

-- Drawing

-- Shows the first header, which is otherwise scrolled off.
local function show_top_header()
    vim.api.nvim_win_call(winid, function()
        local view = vim.fn.winsaveview()
        if rows[1] and view.topline == 1 and view.topfill == 0 then
            vim.fn.winrestview({ topline = 1, topfill = 1 })
        end
    end)
end

local function show_done()
    vim.api.nvim_buf_clear_namespace(bufnr, done_namespace, 0, -1)
    if #rows == 0 then
        local lines = done_lines(
            #session.files,
            vim.api.nvim_win_get_width(winid),
            vim.api.nvim_win_get_height(winid)
        )
        vim.api.nvim_buf_set_extmark(
            bufnr,
            done_namespace,
            0,
            0,
            { virt_lines = lines, virt_lines_leftcol = true }
        )
    end
end

local function mark_selected()
    vim.api.nvim_buf_clear_namespace(bufnr, selected_namespace, 0, -1)
    for i, row in ipairs(rows) do
        if row.file.repo_path == selected_repo_path then
            vim.api.nvim_buf_set_extmark(
                bufnr,
                selected_namespace,
                i - 1,
                0,
                { line_hl_group = "ReviewPanelLine" }
            )
            return i
        end
    end
end

-- Cursor goes to the line, else the selected file, else the first row.
local function draw(cursor_line)
    rows = build_rows(session.files)
    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(
        bufnr,
        0,
        -1,
        false,
        vim.tbl_map(function(row)
            return row.text
        end, rows)
    )
    vim.bo[bufnr].modifiable = false
    vim.api.nvim_buf_clear_namespace(bufnr, rows_namespace, 0, -1)
    for i, row in ipairs(rows) do
        for _, mark in ipairs(row.extmarks) do
            vim.api.nvim_buf_set_extmark(bufnr, rows_namespace, i - 1, mark[1], mark[2])
        end
    end
    local selected_row = mark_selected()
    cursor_line = cursor_line or selected_row
    vim.api.nvim_win_set_cursor(winid, { math.max(math.min(cursor_line or 1, #rows), 1), 0 })
    show_top_header()
    show_done()
    -- The winbar only redraws itself on window events.
    vim.cmd.redrawstatus({ bang = true })
end

-- Redraws, keeping the cursor.
function M.refresh()
    if M.is_open() then
        draw(vim.api.nvim_win_get_cursor(winid)[1])
    end
end

-- Actions

local function mark_reviewed(first, last)
    local repo_paths = vim.tbl_map(function(row)
        return row.file.repo_path
    end, vim.list_slice(rows, first, last))
    if #repo_paths > 0 then
        session.review(repo_paths, first)
        render.review_changed(repo_paths)
        draw(first)
    end
end

local function undo_or_redo(step)
    local cursor_line, repo_paths = step(vim.fn.line("."))
    if cursor_line then
        render.review_changed(repo_paths)
        draw(cursor_line)
    end
end

-- The previous window, any other one, or a new one.
local function target_window()
    for _, candidate in ipairs({
        vim.fn.win_getid(vim.fn.winnr("#")),
        unpack(vim.api.nvim_tabpage_list_wins(0)),
    }) do
        if
            candidate ~= 0
            and candidate ~= winid
            and vim.api.nvim_win_get_config(candidate).relative == ""
        then
            return candidate
        end
    end
    vim.cmd("botright vnew")
    return vim.api.nvim_get_current_win()
end

-- Opens the file at its first hunk, keeping focus in the window it was asked from.
local function open_file(file, target_win, focus_win)
    vim.api.nvim_set_current_win(target_win)
    if file.is_deleted then
        vim.api.nvim_win_set_buf(target_win, deleted.open(file.path))
    else
        vim.cmd.edit(vim.fn.fnameescape(file.path))
        local first_hunk = render.first_hunk(vim.api.nvim_get_current_buf())
        if first_hunk then
            vim.api.nvim_win_set_cursor(0, { math.max(first_hunk.new_start, 1), 0 })
            vim.cmd("normal! zz")
            render.reveal(vim.api.nvim_get_current_buf())
        end
    end
    vim.api.nvim_set_current_win(focus_win)
end

-- From another window, it opens in that one.
local function open_row(line, from_win)
    local file = rows[line] and rows[line].file
    if not file then
        return
    end
    -- Opening it clears its dot.
    local has_dot = file:changed_after_review() or file:is_unseen()
    if has_dot then
        session.mark_opened(file.repo_path)
    end
    local target = from_win or target_window()
    if deleted.repo_path(vim.api.nvim_win_get_buf(target)) == file.repo_path then
        return has_dot and draw(line)
    end
    selected_repo_path = file.repo_path
    if has_dot then
        draw(line)
    else
        mark_selected()
    end
    if from_win then
        vim.api.nvim_win_set_cursor(winid, { line, 0 })
    end
    opening = true
    local ok, err = pcall(open_file, file, target, from_win or winid)
    opening = false
    assert(ok, err)
end

local function open_selected_row()
    open_row(vim.fn.line("."))
end

local function selected_line()
    for i, row in ipairs(rows) do
        if row.file.repo_path == selected_repo_path then
            return i
        end
    end
end

local function step_file(step)
    if not M.is_open() then
        return
    end
    local current = vim.api.nvim_get_current_win()
    local in_panel = current == winid
    local from = in_panel and vim.fn.line(".") or selected_line() or (step > 0 and 0 or #rows + 1)
    local line = math.min(math.max(from + step, 1), #rows)
    if rows[line] then
        if in_panel then
            vim.api.nvim_win_set_cursor(winid, { line, 0 })
        end
        open_row(line, not in_panel and current or nil)
    end
end

-- Global while the panel exists, so they work from any buffer, giving back what they replaced.
local global_keys

local function remove_global_keys()
    for lhs, previous in pairs(global_keys or {}) do
        pcall(vim.keymap.del, "n", lhs)
        if not vim.tbl_isempty(previous) then
            vim.fn.mapset("n", false, previous)
        end
    end
    global_keys = nil
end

local function set_global_keys()
    remove_global_keys()
    global_keys = {}
    local keymaps = config.options.keymaps
    for _, key in ipairs({ { keymaps.next_file, 1 }, { keymaps.prev_file, -1 } }) do
        local lhs, step = key[1], key[2]
        if lhs then
            global_keys[lhs] = vim.fn.maparg(lhs, "n", false, true)
            vim.keymap.set("n", lhs, function()
                step_file(step)
            end)
        end
    end
end

function M.operator()
    mark_reviewed(vim.fn.line("'["), vim.fn.line("']"))
end

local function create_buffer()
    bufnr, saved_view = vim.api.nvim_create_buf(false, true), nil
    vim.bo[bufnr].filetype = "review"
    local keymaps = config.options.keymaps
    local function map(mode, lhs, rhs, opts)
        if lhs then
            vim.keymap.set(mode, lhs, rhs, vim.tbl_extend("force", { buffer = bufnr }, opts or {}))
        end
    end
    -- Scrolling without moving, like zz, hides it too.
    vim.api.nvim_create_autocmd(
        { "CursorMoved", "WinScrolled" },
        { buffer = bufnr, callback = show_top_header }
    )
    -- To restore after another buffer replaces it.
    vim.api.nvim_create_autocmd("BufWinLeave", {
        buffer = bufnr,
        callback = function()
            saved_view = vim.api.nvim_get_current_win() == winid and vim.fn.winsaveview()
                or saved_view
        end,
    })
    map("n", keymaps.open, open_selected_row)
    map("n", "<2-LeftMouse>", open_selected_row)
    map("n", keymaps.mark_reviewed, function()
        vim.o.operatorfunc = "v:lua.require'review.ui.panel'.operator"
        return "g@"
    end, { expr = true })
    -- Doubled reviews the current line, like dd.
    map("o", keymaps.mark_reviewed, "_")
    map("x", keymaps.mark_reviewed, function()
        local first, last = vim.fn.line("v"), vim.fn.line(".")
        vim.cmd("normal! \27")
        mark_reviewed(math.min(first, last), math.max(first, last))
    end)
    map("n", keymaps.undo, function()
        undo_or_redo(session.undo)
    end)
    map("n", keymaps.redo, function()
        undo_or_redo(session.redo)
    end)
end

-- Window

-- Below 1 is a ratio of the editor's width.
local function panel_width()
    local width = config.options.width
    return width < 1 and math.max(math.floor(vim.o.columns * width), 1) or width
end

local function first_window(layout)
    return layout[1] == "leaf" and layout[2] or first_window(layout[2][1])
end

-- One window of each column of the editor, left to right.
local function column_windows()
    local layout = vim.fn.winlayout()
    local columns = layout[1] == "row" and layout[2] or { layout }
    return vim.tbl_map(first_window, columns)
end

-- Splitting takes the width from the window beside it, so each column gives up the same share, the last taking the rest.
local function share_width(windows, widths, taken)
    local count = #windows
    for i = 1, count - 1 do
        local share = math.floor(taken / count) + (i <= taken % count and 1 or 0)
        vim.api.nvim_win_set_width(windows[i], widths[i] - share)
    end
end

-- Unless just loaded, shows the last load and schedules a reload. Open in another tab, it moves here.
function M.toggle(just_loaded)
    local here = M.is_here()
    M.close()
    if here then
        return
    end
    if not just_loaded then
        require("review.git").schedule_change()
    end
    session.load_progress()
    -- Selects the current file.
    local repo_path = deleted.repo_path(vim.api.nvim_get_current_buf())
    if session.by_repo_path[repo_path] then
        selected_repo_path = repo_path
    end
    if not (bufnr and vim.api.nvim_buf_is_valid(bufnr)) then
        create_buffer()
    end
    local columns = column_windows()
    local widths = vim.tbl_map(vim.api.nvim_win_get_width, columns)
    vim.cmd("topleft vertical " .. panel_width() .. "split")
    winid = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(winid, bufnr)
    for option, value in pairs(window_options) do
        vim.wo[winid][0][option] = value
    end
    share_width(columns, widths, vim.api.nvim_win_get_width(winid) + 1)
    draw()
    set_global_keys()
    vim.api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(winid),
        once = true,
        callback = remove_global_keys,
    })
end

-- The last window cannot close, so it shows an empty buffer instead, forgotten first so guard leaves it.
function M.close()
    remove_global_keys()
    if M.is_open() and not pcall(vim.api.nvim_win_close, winid, false) then
        local lone = winid
        winid = nil
        vim.api.nvim_win_call(lone, vim.cmd.enew)
    end
end

-- Moves a buffer opened in the panel, like with :edit, to the previous window and focuses it.
function M.guard()
    if
        not (
            winid
            and vim.api.nvim_win_is_valid(winid)
            and bufnr
            and vim.api.nvim_buf_is_valid(bufnr)
        )
    then
        return
    end
    local opened_buf = vim.api.nvim_win_get_buf(winid)
    if opened_buf == bufnr then
        return
    end
    local cursor_pos = vim.api.nvim_win_get_cursor(winid)
    local target = target_window()
    vim.api.nvim_win_set_buf(winid, bufnr)
    -- None when it was replaced without leaving it, like without autocmds.
    if saved_view then
        vim.api.nvim_win_call(winid, function()
            vim.fn.winrestview(saved_view)
        end)
    end
    vim.api.nvim_win_set_buf(target, opened_buf)
    vim.api.nvim_win_set_cursor(target, cursor_pos)
    vim.api.nvim_set_current_win(target)
end

function M.follow(entered_buf)
    local repo_path = deleted.repo_path(entered_buf)
    if not opening and repo_path ~= selected_repo_path and session.by_repo_path[repo_path] then
        selected_repo_path = repo_path
        if M.is_open() then
            mark_selected()
        end
    end
end

-- Keeps a ratio width after the editor resizes.
function M.fit()
    if M.is_open() and config.options.width < 1 then
        vim.api.nvim_win_set_width(winid, panel_width())
    end
end

function M.resized()
    if M.is_open() and vim.tbl_contains(vim.v.event.windows, winid) then
        show_done()
    end
end

-- Restores panel options changed by :set while in it.
function M.option_set()
    local option = vim.fn.expand("<amatch>")
    if
        window_options[option] ~= nil
        and M.is_open()
        and vim.api.nvim_get_current_win() == winid
    then
        vim.wo[winid][0][option] = window_options[option]
    end
end

-- Columns

-- The branches and the progress %.
function M.winbar()
    local remaining_weight = 0
    for _, row in ipairs(rows) do
        remaining_weight = remaining_weight + row.file.progress_weight
    end
    local total_weight = session.total_progress_weight
    local branches = ("%s  %s"):format(session.branch, session.base_ref)
    if total_weight == 0 and #rows == 0 then
        return branches:gsub("%%", "%%%%") .. "%=" .. FULL .. " "
    end
    -- 100% only once no files are left.
    local done = #rows == 0
    local percent = done and 100
        or total_weight > 0 and math.min(
            math.floor((total_weight - remaining_weight) / total_weight * 100),
            99
        )
        or 0
    local icon = done and FULL
        or percent == 0 and EMPTY
        or PROGRESS[math.max(math.ceil(percent * #PROGRESS / 100), 1)]
    local progress = config.options.percent and ("%d%%%% %s"):format(percent, icon) or icon
    if vim.fn.strdisplaywidth(branches .. progress) + 7 > vim.api.nvim_win_get_width(0) then
        branches = " " .. session.base_ref
    end
    -- Escaped, as git allows % in a ref.
    return branches:gsub("%%", "%%%%") .. "%=" .. progress .. " "
end

-- The tree in the number column.
function M.number()
    local row = rows[vim.v.lnum]
    if not row then
        return ""
    end
    return (row.file.repo_path == selected_repo_path and "%#ReviewPanelNr#" or "")
        .. (row.ends_group and "└─" or "├─")
end

return M
