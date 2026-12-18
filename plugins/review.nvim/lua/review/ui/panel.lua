-- The side panel of files to review: its rows, window, keymaps and drawing.
local config = require("review.config")
local deleted = require("review.ui.deleted")
local render = require("review.ui.render")
local session = require("review.session")
local no_splits = require("shared.plugin").no_splits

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
-- The reviewed files' window under it, when viewed.enabled.
local viewed_bufnr, viewed_winid
-- While it splits a window for a file.
local splitting
-- The file last opened, and whether it is opening, as a link opens as its target's buffer.
local selected_repo_path, opening
-- The panel's view before another buffer replaced it.
local saved_view
-- As last drawn.
local rows, viewed_rows = {}, {}

local window_options = {
    number = true,
    relativenumber = false,
    cursorline = false,
    wrap = false,
    list = false,
    spell = false,
    winfixwidth = true,
    -- Kept by :only, closed only by commands aimed at it.
    winpinned = true,
    signcolumn = "no",
    statuscolumn = " %=%{%v:lua.require'review.ui.panel'.number()%}%#WinSeparator# ",
    winbar = " " .. ICON .. " %{%v:lua.require'review.ui.panel'.winbar()%}",
    -- Neovim briefly draws a removed header's row as diff filler.
    winhighlight = "DiffDelete:Normal",
}

function M.is_open()
    return winid ~= nil
        and vim.api.nvim_win_is_valid(winid)
        and vim.api.nvim_win_get_buf(winid) == bufnr
end

-- No line between the panel and the viewed window, its winbar parts them, and the column's border runs straight on.
local function no_horizontal_line(win)
    local global = vim.o.fillchars
    local vert = global:match("vert:([^,]+)") or "│"
    vim.wo[win][0].fillchars = (global ~= "" and global .. "," or "")
        .. "horiz: ,horizup: ,horizdown: ,diff: ,vertleft:"
        .. vert
end

local function viewed_window_options()
    return vim.tbl_extend("force", window_options, {
        statuscolumn = " %=%{%v:lua.require'review.ui.panel'.viewed_number()%}%#WinSeparator# ",
        winbar = " " .. config.options.viewed.icon .. " Viewed",
        winfixheight = true,
    })
end

local function viewed_is_open()
    return viewed_winid ~= nil
        and vim.api.nvim_win_is_valid(viewed_winid)
        and vim.api.nvim_win_get_buf(viewed_winid) == viewed_bufnr
end

local function in_viewed()
    return viewed_winid ~= nil and vim.api.nvim_get_current_win() == viewed_winid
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

-- Unresolved threads on the file, without loading threads when they are off.
local function open_thread_count(file)
    local forge = package.loaded["review.forge"]
    return forge and forge.open_counts[file.repo_path]
end

-- The files kept, by directory, and the directories sorted.
local function group_by_dir(files, keep)
    local by_dir, dirs = {}, {}
    for _, file in ipairs(files) do
        if keep(file) then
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

-- The unresolved threads, then "+added -removed", in the viewed window as shown when reviewed, as chunks.
local function count_chunks(file, viewed)
    local chunks = {}
    local open_threads = open_thread_count(file)
    if open_threads then
        local icon = config.options.forge.thread_icon
        table.insert(
            chunks,
            { (icon ~= "" and icon .. " " or "") .. open_threads .. " ", "ReviewPanelThreads" }
        )
    end
    if not (viewed or file:needs_review()) then
        return chunks
    end
    local lines_added, lines_removed
    if viewed then
        lines_added, lines_removed = file:viewed_counts()
    else
        lines_added, lines_removed = file:counts_to_show()
    end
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
local function extmarks(file, text, header, viewed)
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
    local counts = count_chunks(file, viewed)
    if #counts > 0 then
        -- A cell over the name, which they otherwise cover in a narrow panel.
        counts[1][1] = " " .. counts[1][1]
        table.insert(
            found,
            { 0, { virt_text = counts, virt_text_pos = "right_align", hl_mode = "combine" } }
        )
    end
    return found
end

local function pending(file)
    return file:needs_review()
end

local function reviewed(file)
    return not file:needs_review()
end

-- Without the viewed window, reviewed files with open threads stay, as they are otherwise out of reach.
local function pending_or_discussed(file)
    return file:needs_review() or open_thread_count(file) ~= nil
end

-- Rows of the files kept: { file, text, header, ends_group, extmarks }. Header is the directory, on a group's first.
local function build_rows(files, keep)
    local by_dir, dirs = group_by_dir(files, keep)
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
        session.count_lines_since_review(vim.tbl_filter(
            pending,
            vim.tbl_map(function(row)
                return row.file
            end, rows)
        ))
    end
    for _, row in ipairs(rows) do
        row.extmarks = extmarks(row.file, row.text, row.header, keep == reviewed)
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
local function show_top_header(win, list)
    vim.api.nvim_win_call(win, function()
        local view = vim.fn.winsaveview()
        if list[1] and view.topline == 1 and view.topfill == 0 then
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

local function mark_selected_in(buf, list)
    vim.api.nvim_buf_clear_namespace(buf, selected_namespace, 0, -1)
    for i, row in ipairs(list) do
        if row.file.repo_path == selected_repo_path then
            vim.api.nvim_buf_set_extmark(
                buf,
                selected_namespace,
                i - 1,
                0,
                { line_hl_group = "ReviewPanelLine" }
            )
            return i
        end
    end
end

local function index_of_selected(list)
    for i, row in ipairs(list) do
        if row.file.repo_path == selected_repo_path then
            return i
        end
    end
end

-- The row in the panel, also marked in the viewed window.
local function mark_selected()
    if viewed_is_open() then
        mark_selected_in(viewed_bufnr, viewed_rows)
    end
    return mark_selected_in(bufnr, rows)
end

local function fill(buf, win, list, cursor_line)
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(
        buf,
        0,
        -1,
        false,
        vim.tbl_map(function(row)
            return row.text
        end, list)
    )
    vim.bo[buf].modifiable = false
    vim.api.nvim_buf_clear_namespace(buf, rows_namespace, 0, -1)
    for i, row in ipairs(list) do
        for _, mark in ipairs(row.extmarks) do
            vim.api.nvim_buf_set_extmark(buf, rows_namespace, i - 1, mark[1], mark[2])
        end
    end
    vim.api.nvim_win_set_cursor(win, { math.max(math.min(cursor_line or 1, #list), 1), 0 })
    show_top_header(win, list)
end

-- Cursor goes to the line, else the selected file, else the first row. The viewed window's stays unless given.
local function draw(cursor_line, viewed_cursor_line)
    local viewed = viewed_is_open()
    rows = build_rows(session.files, viewed and pending or pending_or_discussed)
    if viewed then
        viewed_rows = build_rows(session.files, reviewed)
        fill(
            viewed_bufnr,
            viewed_winid,
            viewed_rows,
            viewed_cursor_line or vim.api.nvim_win_get_cursor(viewed_winid)[1]
        )
    end
    fill(bufnr, winid, rows, cursor_line or index_of_selected(rows))
    mark_selected()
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

-- The cursor goes to the line in the window the action is in.
local function draw_at(line)
    if in_viewed() then
        draw(vim.api.nvim_win_get_cursor(winid)[1], line)
    else
        draw(line)
    end
end

-- In the viewed window, back to review.
local function mark_reviewed(first, last)
    local viewed = in_viewed()
    local repo_paths = vim.tbl_map(function(row)
        return row.file.repo_path
    end, vim.list_slice(viewed and viewed_rows or rows, first, last))
    if #repo_paths > 0 then
        (viewed and session.unreview or session.review)(repo_paths, first)
        render.review_changed(repo_paths)
        draw_at(first)
    end
end

local function undo_or_redo(step)
    local cursor_line, repo_paths = step(vim.fn.line("."))
    if cursor_line then
        render.review_changed(repo_paths)
        draw_at(cursor_line)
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
            and candidate ~= viewed_winid
            and vim.api.nvim_win_get_config(candidate).relative == ""
        then
            return candidate
        end
    end
    splitting = true
    vim.cmd("botright vnew")
    splitting = false
    return vim.api.nvim_get_current_win()
end

local function go_to_first_hunk()
    local first_hunk = render.first_hunk(vim.api.nvim_get_current_buf())
    if first_hunk then
        vim.api.nvim_win_set_cursor(0, { math.max(first_hunk.new_start, 1), 0 })
        vim.cmd("normal! zz")
        render.reveal(vim.api.nvim_get_current_buf())
    end
end

-- Opens the file at its first hunk, keeping focus in the window it was asked from.
local function open_file(file, target_win, focus_win)
    vim.api.nvim_set_current_win(target_win)
    if file.is_deleted then
        vim.api.nvim_win_set_buf(target_win, deleted.open(file.repo_path))
    else
        vim.cmd.edit(vim.fn.fnameescape(file.path))
        go_to_first_hunk()
    end
    vim.api.nvim_set_current_win(focus_win)
end

-- From another window, it opens in that one.
local function open_row(list, line, from_win)
    local file = list[line] and list[line].file
    if not file then
        return
    end
    -- Opening it clears its dot.
    local has_dot = file:changed_after_review() or file:is_unseen()
    if has_dot then
        session.mark_opened(file.repo_path)
    end
    local focus = vim.api.nvim_get_current_win()
    local target = from_win or target_window()
    if deleted.repo_path(vim.api.nvim_win_get_buf(target)) == file.repo_path then
        return has_dot and draw_at(line)
    end
    selected_repo_path = file.repo_path
    if has_dot then
        draw_at(line)
    else
        mark_selected()
    end
    opening = true
    local ok, err = pcall(open_file, file, target, focus)
    opening = false
    assert(ok, err)
end

local function open_selected_row()
    open_row(in_viewed() and viewed_rows or rows, vim.fn.line("."))
end

local function step_file(step)
    if not M.is_open() then
        return
    end
    local current = vim.api.nvim_get_current_win()
    local in_panel = current == winid
    local from = in_panel and vim.fn.line(".")
        or index_of_selected(rows)
        or (step > 0 and 0 or #rows + 1)
    local line = math.min(math.max(from + step, 1), #rows)
    if rows[line] then
        vim.api.nvim_win_set_cursor(winid, { line, 0 })
        open_row(rows, line, not (in_panel or in_viewed()) and current or nil)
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
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = "review"
    local keymaps = config.options.keymaps
    local function map(mode, lhs, rhs, opts)
        if lhs then
            vim.keymap.set(mode, lhs, rhs, vim.tbl_extend("force", { buffer = buf }, opts or {}))
        end
    end
    -- Scrolling without moving, like zz, hides it too. In its windows, as WinScrolled fires in the current one.
    vim.api.nvim_create_autocmd({ "CursorMoved", "WinScrolled" }, {
        buf = buf,
        callback = function()
            for _, win in ipairs(vim.fn.win_findbuf(buf)) do
                show_top_header(win, buf == viewed_bufnr and viewed_rows or rows)
            end
        end,
    })
    -- To restore after another buffer replaces it.
    vim.api.nvim_create_autocmd("BufWinLeave", {
        buf = buf,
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
    return buf
end

-- Window

-- Below 1 is a ratio of the editor's width.
local function panel_width()
    local width = config.options.width
    return width < 1 and math.max(math.floor(vim.o.columns * width), 1) or width
end

-- Below 1 is a ratio of the column's height.
local function viewed_height()
    local height = config.options.viewed.height
    if height >= 1 then
        return height
    end
    local column = vim.api.nvim_win_get_height(winid) + vim.api.nvim_win_get_height(viewed_winid)
    return math.max(math.floor(column * height), 1)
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
        vim.api.nvim_win_resize(windows[i], widths[i] - share, -1)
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
        bufnr, saved_view = create_buffer(), nil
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
    if config.options.viewed.enabled then
        if not (viewed_bufnr and vim.api.nvim_buf_is_valid(viewed_bufnr)) then
            viewed_bufnr = create_buffer()
        end
        vim.cmd("belowright split")
        viewed_winid = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(viewed_winid, viewed_bufnr)
        for option, value in pairs(viewed_window_options()) do
            vim.wo[viewed_winid][0][option] = value
        end
        vim.api.nvim_win_resize(viewed_winid, -1, viewed_height())
        no_horizontal_line(winid)
        no_horizontal_line(viewed_winid)
        vim.api.nvim_set_current_win(winid)
    end
    draw()
    set_global_keys()
    local function allow()
        return splitting
    end
    no_splits(winid, allow)
    if config.options.viewed.enabled then
        no_splits(viewed_winid, allow)
    end
    local viewed = viewed_winid
    vim.api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(winid),
        once = true,
        callback = function()
            remove_global_keys()
            vim.schedule(function()
                if viewed and vim.api.nvim_win_is_valid(viewed) then
                    pcall(vim.api.nvim_win_close, viewed, false)
                end
            end)
        end,
    })
end

-- The last window cannot close, so it shows an empty buffer instead, forgotten first so guard leaves it.
function M.close()
    remove_global_keys()
    if viewed_is_open() then
        local viewed = viewed_winid
        viewed_winid = nil
        if not pcall(vim.api.nvim_win_close, viewed, false) then
            vim.api.nvim_win_call(viewed, vim.cmd.enew)
        end
    end
    if M.is_open() and not pcall(vim.api.nvim_win_close, winid, false) then
        local lone = winid
        winid = nil
        vim.api.nvim_win_call(lone, vim.cmd.enew)
    end
end

local function guard_window(win, buf, view)
    if not (win and vim.api.nvim_win_is_valid(win) and buf and vim.api.nvim_buf_is_valid(buf)) then
        return
    end
    local opened_buf = vim.api.nvim_win_get_buf(win)
    if opened_buf == buf then
        return
    end
    local cursor_pos = vim.api.nvim_win_get_cursor(win)
    local target = target_window()
    vim.api.nvim_win_set_buf(win, buf)
    -- None when it was replaced without leaving it, like without autocmds.
    if view then
        vim.api.nvim_win_call(win, function()
            vim.fn.winrestview(view)
        end)
    end
    vim.api.nvim_win_set_buf(target, opened_buf)
    vim.api.nvim_win_set_cursor(target, cursor_pos)
    vim.api.nvim_set_current_win(target)
end

-- Moves a buffer opened in the panel or the viewed window, like with :edit, to the previous window and focuses it.
function M.guard()
    guard_window(winid, bufnr, saved_view)
    guard_window(viewed_winid, viewed_bufnr)
end

-- Shows another review's files, at the file in the window beside it, else the first.
function M.switched()
    selected_repo_path = nil
    for _, win in ipairs({
        vim.fn.win_getid(vim.fn.winnr("#")),
        unpack(vim.api.nvim_tabpage_list_wins(0)),
    }) do
        if win ~= 0 and win ~= winid and win ~= viewed_winid then
            local repo_path = deleted.repo_path(vim.api.nvim_win_get_buf(win))
            if session.by_repo_path[repo_path] then
                selected_repo_path = repo_path
                break
            end
        end
    end
    if viewed_is_open() then
        vim.api.nvim_win_set_cursor(viewed_winid, { 1, 0 })
    end
    draw()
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
        vim.api.nvim_win_resize(winid, panel_width(), -1)
    end
    if viewed_is_open() and config.options.viewed.height < 1 then
        vim.api.nvim_win_resize(viewed_winid, -1, viewed_height())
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
    local win = vim.api.nvim_get_current_win()
    local options = M.is_open() and win == winid and window_options
        or viewed_is_open() and win == viewed_winid and viewed_window_options()
    if options and options[option] ~= nil then
        vim.wo[win][0][option] = options[option]
    end
end

-- Columns

-- The branches and the progress %.
function M.winbar()
    local remaining_weight, remaining = 0, 0
    for _, row in ipairs(rows) do
        if row.file:needs_review() then
            remaining_weight, remaining = remaining_weight + row.file.progress_weight, remaining + 1
        end
    end
    local total_weight = session.total_progress_weight
    local branches = ("%s  %s"):format(session.branch, session.base_ref)
    local forge = package.loaded["review.forge.state"]
    local approved_icon, approved_hl = "", nil
    if forge and forge.found then
        approved_icon = forge.approved and config.options.forge.approved_icon
            or config.options.forge.unapproved_icon
        approved_hl = forge.approved and "ReviewPanelApproved" or "ReviewPanelUnapproved"
    end
    local approved_text = approved_icon ~= "" and " " .. approved_icon or ""
    local approved = approved_icon ~= "" and (" %%#%s#%s%%*"):format(approved_hl, approved_icon)
        or ""
    if total_weight == 0 and remaining == 0 then
        return branches:gsub("%%", "%%%%") .. "%= " .. FULL .. approved .. " "
    end
    -- 100% only once no files are left.
    local done = remaining == 0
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
    local progress_width =
        vim.fn.strdisplaywidth(config.options.percent and ("%d%% %s"):format(percent, icon) or icon)
    if
        vim.fn.strdisplaywidth(branches .. approved_text) + progress_width + 7
        > vim.api.nvim_win_get_width(0)
    then
        branches = " " .. session.base_ref
    end
    -- Escaped, as git allows % in a ref.
    return branches:gsub("%%", "%%%%") .. "%= " .. progress .. approved .. " "
end

local function tree(list)
    local row = list[vim.v.lnum]
    if not row then
        return ""
    end
    return (row.file.repo_path == selected_repo_path and "%#ReviewPanelNr#" or "")
        .. (row.ends_group and "└─" or "├─")
end

-- The tree in the number column.
function M.number()
    return tree(rows)
end

function M.viewed_number()
    return tree(viewed_rows)
end

return M
