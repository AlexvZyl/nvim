local h = require("tests.helpers")

local T = {}

-- Committed: line 10 modified. Uncommitted: line 5 modified, line 7 deleted and the committed line 10 deleted.
local function setup()
    local committed = h.edit(h.lines(12), { [10] = "mod 10" })
    h.repo(
        h.lines(12),
        committed,
        h.edit(committed, { [5] = "local 5", [7] = false, [10] = false })
    )
    return h.open()
end

-- The mark of the namespace starting on the line.
local function find(buf, namespace, line)
    return h.marks(buf, namespace, line, line)[1]
end

function T.committed_lines_have_their_sign_and_background()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = "mod 10" }))
    local buf = h.open()
    local mark = find(buf, "review", 10)
    assert(mark, "no mark on the committed line")
    assert(mark[4].sign_text == h.sign_cells(false), vim.inspect(mark[4].sign_text))
    assert(
        mark[4].line_hl_group == "ReviewAdd"
            and mark[4].priority == require("review.config").options.sign_priority,
        vim.inspect(mark[4])
    )
    local deleted = h.virt_lines(find(buf, "review_deleted", 10))
    assert(
        #deleted == 1 and deleted[1].text == "line 10" and deleted[1].sign == h.sign(false),
        vim.inspect(deleted)
    )
    assert(deleted[1].group == "ReviewSignDelete")
end

-- Drawn by a statuscolumn, the sign also shows on wrapped rows.
function T.a_statuscolumn_draws_the_sign_on_wrapped_rows()
    h.repo(h.lines(3), h.edit(h.lines(3), { [2] = ("long "):rep(60) }))
    local buf = h.open()
    vim.wo.statuscolumn = "%{%v:lua.require'review'.statuscolumn()%}"
    -- Settled, as deleted lines lead their sign with a space under a statuscolumn.
    h.flush()
    require("review.ui.render").settled()
    h.flush()
    local wincol = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].wincol
    local row = vim.fn.screenpos(0, 2, 1).row
    local signs = vim.tbl_map(function(screen_row)
        return vim.fn.screenstring(screen_row, wincol)
    end, { row - 1, row, row + 1 })
    local mark = find(buf, "review", 2)
    vim.wo.statuscolumn = ""
    require("review").stop()
    local sign = vim.fn.strcharpart(h.sign_cells(false), 0, 1)
    assert(vim.deep_equal(signs, { " ", sign, sign }), vim.inspect(signs))
    -- Blank, so the sign column keeps the line's background.
    assert(
        mark[4].sign_text == "  " and mark[4].sign_hl_group == "ReviewAddNr",
        vim.inspect(mark[4])
    )
end

function T.uncommitted_lines_have_their_sign()
    local buf = setup()
    local mark = find(buf, "review", 5)
    assert(mark, "no mark on the uncommitted line")
    assert(mark[4].sign_text == h.sign_cells(true), vim.inspect(mark[4].sign_text))
    assert(mark[4].sign_hl_group == "ReviewSignLocalAdd")
    assert(mark[4].line_hl_group == "ReviewLocalAdd")
end

function T.uncommitted_deletions_are_shown_with_a_dashed_sign()
    local buf = setup()
    local deleted = {}
    for _, mark in ipairs(h.marks(buf, "review_deleted", 1, 12)) do
        vim.list_extend(deleted, h.virt_lines(mark))
    end
    local by_text = {}
    for _, line in ipairs(deleted) do
        by_text[line.text] = line
    end
    assert(
        by_text["line 5"] and by_text["line 5"].group == "ReviewSignLocalDelete",
        vim.inspect(deleted)
    )
    assert(by_text["line 7"] and by_text["line 7"].sign == h.sign(true), vim.inspect(deleted))
    -- Deleting a line added by a commit shows it as deleted locally, under the line it replaced.
    assert(
        by_text["mod 10"] and by_text["mod 10"].group == "ReviewSignLocalDelete",
        vim.inspect(deleted)
    )
    assert(
        by_text["line 10"] and by_text["line 10"].group == "ReviewSignDelete",
        vim.inspect(deleted)
    )
end

-- The text of all deleted lines from the top, in the order they show.
local function deleted_texts(buf)
    local texts = {}
    for _, mark in ipairs(h.marks(buf, "review_deleted", 1, vim.api.nvim_buf_line_count(buf))) do
        for _, line in ipairs(h.virt_lines(mark)) do
            table.insert(texts, line.text)
        end
    end
    return texts
end

-- Saving reads the file from git again, which keeps what it worked out before when that did not change.
function T.saving_keeps_the_deleted_lines()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = false }))
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    h.keys("5Gdd")
    vim.cmd("silent write")
    local texts, signs = deleted_texts(buf), {}
    for _, mark in ipairs(h.marks(buf, "review_deleted", 1, vim.api.nvim_buf_line_count(buf))) do
        for _, line in ipairs(h.virt_lines(mark)) do
            table.insert(signs, line.sign)
        end
    end
    require("review").stop()
    assert(vim.deep_equal(texts, { "line 5", "line 10" }), vim.inspect(texts))
    assert(vim.deep_equal(signs, { h.sign(true), h.sign(false) }), vim.inspect(signs))
end

-- Deleted lines show in the order they were in, wherever they were deleted.
local function shows_in_order(committed, working, texts)
    committed = h.edit(h.lines(12), committed)
    h.repo(h.lines(12), committed, h.edit(committed, working))
    local shown = deleted_texts(h.open())
    assert(vim.deep_equal(shown, texts), vim.inspect(shown))
end

function T.deleted_lines_show_in_order_when_deleted_before_committed_deletions()
    shows_in_order({ [6] = false, [7] = false }, { [5] = false }, { "line 5", "line 6", "line 7" })
end

function T.deleted_lines_show_in_order_when_deleted_after_committed_deletions()
    shows_in_order({ [6] = false }, { [6] = false }, { "line 6", "line 7" })
end

function T.deleted_lines_show_in_order_when_a_committed_change_is_deleted()
    shows_in_order({ [6] = "mod 6" }, { [6] = false }, { "line 6", "mod 6" })
end

function T.deleting_everything_renders()
    h.repo(h.lines(3), h.lines(3), {})
    local buf = h.open()
    local marks = h.marks(buf, "review_deleted", 1, 1)
    assert(#marks == 1 and #h.virt_lines(marks[1]) == 3, vim.inspect(marks))
end

function T.deletion_at_the_end_goes_below_the_last_line()
    h.repo(h.lines(5), h.lines(4))
    local buf = h.open()
    local mark = h.marks(buf, "review_deleted", 1, 5)[1]
    assert(mark and mark[2] == 3 and not mark[4].virt_lines_above, vim.inspect(mark))
end

-- In a window that wraps, a deleted line longer than it wraps too, each row with the sign.
function T.long_deleted_lines_wrap_with_the_window()
    local long = ("word "):rep(100)
    h.repo({ long, "keep" }, { "keep" })
    local buf = h.open()
    local rows = h.virt_lines(h.marks(buf, "review_deleted", 1, 1)[1])
    local text = table.concat(vim.tbl_map(function(row)
        assert(row.sign == h.sign(false), vim.inspect(row))
        return row.text
    end, rows))
    -- What is left of the window after the rows' own gutter, a space and the sign.
    local width = vim.api.nvim_win_get_width(0) - 2
    assert(#rows == math.ceil(#long / width), ("%d rows over %d cells"):format(#rows, width))
    assert(text:gsub(" ", "") == long:gsub(" ", ""), text)
end

-- Control characters show as two cells, like ^A, so fewer of them fit a row.
function T.deleted_lines_with_control_characters_wrap_at_the_window()
    local long = ("\1"):rep(150)
    h.repo({ long, "keep" }, { "keep" })
    local buf = h.open()
    local rows = h.marks(buf, "review_deleted", 1, 1)[1][4].virt_lines
    local width = vim.api.nvim_win_get_width(0)
    local widest = 0
    for _, chunks in ipairs(rows) do
        local text = table.concat(vim.tbl_map(function(chunk)
            return chunk[1]
        end, chunks))
        widest = math.max(widest, vim.fn.strdisplaywidth(vim.trim(text)))
    end
    assert(#rows > 1 and widest <= width, vim.inspect({ #rows, widest, width }))
end

-- Without a sign column the sign takes its one cell, so the rows still fit the window.
function T.deleted_lines_without_a_sign_column_fit_the_window()
    h.repo({ ("x"):rep(500), "keep" }, { "keep" })
    vim.wo.signcolumn = "no"
    local buf = h.open()
    local width = vim.api.nvim_win_get_width(0)
    local widest = 0
    for _, chunks in ipairs(h.marks(buf, "review_deleted", 1, 1)[1][4].virt_lines) do
        local text = table.concat(vim.tbl_map(function(chunk)
            return chunk[1]
        end, chunks))
        widest = math.max(widest, vim.api.nvim_strwidth(vim.trim(text)))
    end
    vim.wo.signcolumn = "auto"
    assert(widest <= width, vim.inspect({ widest, width }))
end

function T.deleted_lines_follow_wrap_being_turned_off()
    h.repo({ ("word "):rep(100), "keep" }, { "keep" })
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    h.flush()
    vim.wo.wrap = false
    -- The main loop fires it, which tests do not reach.
    vim.api.nvim_exec_autocmds("OptionSet", { pattern = "wrap" })
    h.flush()
    local rows = h.virt_lines(h.marks(buf, "review_deleted", 1, 1)[1])
    vim.wo.wrap = true
    require("review").stop()
    assert(#rows == 1, #rows)
end

-- Tabs go to the next tabstop and the text scrolls with the window, a cell at a time.
function T.deleted_lines_expand_tabs_and_scroll()
    h.repo({ "\tcafé x\t日y", "keep" }, { "keep" })
    local buf = h.open()
    vim.bo[buf].tabstop, vim.wo.wrap = 4, false
    local width
    local function text(leftcol)
        vim.fn.winrestview({ leftcol = leftcol })
        require("review.ui.render").update(buf)
        local chunks = h.marks(buf, "review_deleted", 1, 1)[1][4].virt_lines[1]
        local texts = vim.tbl_map(function(chunk)
            return chunk[1]
        end, chunks)
        -- Padded to the edge of the window however far it is scrolled.
        width = math.min(width or math.huge, vim.fn.strdisplaywidth(table.concat(texts)))
        return table.concat(texts, "", 3, #texts - 1)
    end
    -- Past the é, which is two bytes and one cell, and through the 日, which is two cells and cut shows as <.
    local shown = { text(0), text(2), text(5), text(8), text(13) }
    vim.wo.wrap = true
    assert(
        vim.deep_equal(
            shown,
            { "    café x  日y", "  café x  日y", "afé x  日y", " x  日y", "<y" }
        ),
        vim.inspect(shown)
    )
    assert(width >= vim.o.columns, width)
end

-- Deleting a line in the middle of a run of changed lines leaves the line after it, which is not changed, unsigned.
function T.deleting_in_a_changed_run_shortens_it()
    h.repo(h.lines(20), h.edit(h.lines(20), { [10] = "mod 10", [11] = "mod 11" }))
    local buf = h.open()
    h.keys("11Gdd")
    local covering = vim.tbl_filter(
        function(mark)
            return mark[2] <= 10 and mark[4].end_row >= 10
        end,
        vim.api.nvim_buf_get_extmarks(
            buf,
            vim.api.nvim_create_namespace("review"),
            0,
            -1,
            { details = true }
        )
    )
    assert(#covering == 0, vim.inspect(covering))
end

-- Deleting the lines from one changed line to the line before the next moves both their marks onto that line.
function T.changed_lines_moved_onto_one_line_keep_one_sign()
    h.repo(h.lines(20), h.edit(h.lines(20), { [3] = "mod 3", [5] = "mod 5" }))
    local buf = h.open()
    h.keys("3G2dd")
    local marks = h.marks(buf, "review", 3, 3)
    assert(#marks == 1, vim.inspect(marks))
end

-- Like a language server editing a file shown in another window, which gets no TextChanged.
function T.edits_without_text_changed_render_once_settled()
    h.repo(h.lines(5), h.lines(5))
    local buf = h.open()
    local render = require("review.ui.render")
    h.keys("ggdG")
    vim.api.nvim_buf_set_lines(buf, 1, 1, false, { "added" })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    render.settled()
    local changed = render.changed_lines(buf)[2]
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
    local ok, err = pcall(render.update, buf)
    assert(changed == "ReviewLocalAdd", vim.inspect(render.changed_lines(buf)))
    assert(ok, err)
end

-- Unloaded, like with :bdelete, it has no lines to draw on until it is read again.
function T.an_unloaded_file_is_not_drawn()
    h.repo(h.lines(12), h.edit(h.lines(12), { [3] = false }))
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    -- The gutter widening redraws the deleted lines once the screen is drawn.
    vim.wo.number = not vim.wo.number
    vim.cmd("redraw")
    vim.cmd("enew")
    vim.cmd.bunload(buf)
    vim.v.errmsg = ""
    h.flush()
    local message = vim.v.errmsg
    vim.cmd.edit("file.txt")
    local marks = h.marks(buf, "review_deleted", 1, 12)
    vim.wo.number = not vim.wo.number
    require("review").stop()
    assert(message == "", message)
    assert(#marks == 1, vim.inspect(marks))
end

-- With the cursor on a line added past the end of the file, which reloading it takes away.
function T.reloading_drops_the_line_the_cursor_was_on()
    h.repo(h.lines(10), h.lines(10))
    h.review("file.txt")
    h.keys("Goadded\27")
    vim.cmd("edit!")
    vim.v.errmsg = ""
    local ok, err = pcall(require("review.ui.render").settled)
    h.flush()
    local active = require("review").active()
    require("review").stop()
    assert(ok, err)
    assert(active and vim.v.errmsg == "", vim.v.errmsg)
end

-- Typing while it is open only gives TextChangedP.
function T.typing_with_the_completion_menu_open_renders()
    h.repo({ "line", "lin" }, { "line", "lin" })
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    local completeopt = vim.o.completeopt
    vim.o.completeopt = "menu,menuone,noinsert"
    h.input("2GA<C-n>")
    h.input("e")
    local open, changed = vim.fn.pumvisible(), require("review.ui.render").changed_lines(buf)[2]
    h.input("<C-e><Esc>")
    vim.o.completeopt = completeopt
    require("review").stop()
    assert(open == 1, "the menu closed")
    assert(changed == "ReviewLocalAdd", vim.inspect(require("review.ui.render").changed_lines(buf)))
end

function T.stopping_clears_the_buffers()
    setup()
    local buf = vim.api.nvim_get_current_buf()
    require("review").stop()
    local left = vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, {})
    assert(#left == 0, vim.inspect(left))
end

-- Without a line break at the end the last line is not changed.
function T.a_file_without_a_line_break_at_the_end_is_unchanged()
    h.repo({ "a", "b" }, { "a", "b" })
    h.commit({ ["file.txt"] = "a\nb\nc" })
    local buf = h.open()
    local mark = h.marks(buf, "review", 3, 3)[1]
    assert(mark and mark[4].sign_text == h.sign_cells(false), vim.inspect(mark))
    assert(
        #h.marks(buf, "review_deleted", 1, 3) == 0,
        vim.inspect(h.marks(buf, "review_deleted", 1, 3))
    )
end

-- Its buffer has the same one empty line as an empty file's.
function T.a_file_of_one_empty_line_is_unchanged()
    h.repo({ "" }, { "" })
    local buf = h.open()
    assert(
        #h.marks(buf, "review_deleted", 1, 1) == 0,
        vim.inspect(h.marks(buf, "review_deleted", 1, 1))
    )
end

-- TextChanged comes before the redraw, rendered later the edit flashes without the deleted lines.
function T.deleted_lines_render_before_the_redraw()
    h.repo(h.lines(12), h.lines(12))
    local buf = h.open()
    vim.cmd("normal! 5Gdd")
    require("review.ui.render").update(buf)
    local deleted = h.virt_lines(h.marks(buf, "review_deleted", 1, 12)[1] or { 0, 0, 0, {} })
    assert(#deleted == 1 and deleted[1].text == "line 5", vim.inspect(deleted))
end

function T.lines_deleted_at_the_top_show_when_opened()
    h.repo(h.lines(12), vim.list_slice(h.lines(12), 3))
    h.review("file.txt")
    local topfill = vim.fn.winsaveview().topfill
    require("review").stop()
    assert(topfill == 2, topfill)
end

-- The panel puts the first hunk in the middle of the window, which hides what is above the first line again.
function T.lines_deleted_at_the_top_show_when_opened_from_the_panel()
    h.repo(h.lines(12), vim.list_slice(h.lines(12), 3))
    local main = h.review()
    h.pick("file.txt")
    local topfill = vim.api.nvim_win_call(main, vim.fn.winsaveview).topfill
    require("review").stop()
    assert(topfill == 2, topfill)
end

-- Width of the number and sign columns of the window.
local function textoff()
    return vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff
end

-- Width of the number and sign columns drawn in the first of the deleted lines.
local function gutter(buf)
    local chunks = h.marks(buf, "review_deleted", 1, 20)[1][4].virt_lines[1]
    local number = chunks[3][2]:match("Number$") and chunks[3][1] or ""
    return vim.fn.strdisplaywidth(chunks[1][1] .. chunks[2][1] .. number)
end

-- The screen columns of the dot on each row of the wrapped deleted line above line 4, and of the last digit of 4's
-- number.
local function dot_and_number_columns(statuscolumn)
    h.repo(h.edit(h.lines(12), { [4] = ("x"):rep(300) }), h.edit(h.lines(12), { [4] = false }))
    vim.wo.number, vim.wo.signcolumn, vim.wo.statuscolumn = true, "yes", statuscolumn
    h.open()
    h.flush()
    local row, textoff = vim.fn.screenpos(0, 4, 1).row, textoff()
    local function last_column(screen_row, text)
        local found
        for column = 1, textoff do
            if vim.fn.screenstring(screen_row, column):find(text) then
                found = column
            end
        end
        return found
    end
    local dot = require("review.config").options.signs.deleted_number
    local columns = { last_column(row - 2, dot), last_column(row - 1, dot), last_column(row, "%d") }
    local chunks = h.marks(0, "review_deleted", 1, 20)[1][4].virt_lines[1]
    table.insert(columns, chunks[3][2])
    vim.wo.number, vim.wo.signcolumn, vim.wo.statuscolumn = false, "auto", ""
    return columns
end

-- In place of the number, as deleted lines have none.
function T.deleted_lines_have_a_dot_for_a_number()
    for _, statuscolumn in ipairs({ "", "%#LineNr# %*%s%=%{v:lnum}%*  " }) do
        local columns = dot_and_number_columns(statuscolumn)
        assert(
            columns[1]
                and columns[1] == columns[3]
                and columns[2] == columns[3]
                and columns[4] == "ReviewDeleteNumber",
            statuscolumn .. vim.inspect(columns)
        )
    end
end

-- The sign of deleted lines in the column of changed lines' signs, after a fold column too.
function T.deleted_lines_have_their_sign_in_the_sign_column()
    for _, statuscolumn in ipairs({ "", "%#LineNr# %*%s%=%{v:lnum}%*  " }) do
        for _, foldcolumn in ipairs({ "0", "2" }) do
            h.repo(h.lines(12), h.edit(h.lines(12), { [4] = false, [8] = "mod 8" }))
            vim.wo.number, vim.wo.signcolumn = true, "yes"
            vim.wo.statuscolumn, vim.wo.foldcolumn = statuscolumn, foldcolumn
            h.open()
            h.flush()
            local function sign_column(screen_row)
                local wincol = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].wincol
                for column = wincol, wincol + textoff() - 1 do
                    if vim.fn.screenstring(screen_row, column) == h.sign(false) then
                        return column
                    end
                end
            end
            local deleted, changed =
                sign_column(vim.fn.screenpos(0, 4, 1).row - 1),
                sign_column(vim.fn.screenpos(0, 7, 1).row)
            vim.wo.number, vim.wo.signcolumn, vim.wo.statuscolumn, vim.wo.foldcolumn =
                false, "auto", "", "0"
            assert(
                deleted and deleted == changed,
                vim.inspect({ statuscolumn, foldcolumn, deleted, changed })
            )
        end
    end
end

-- Over the sign column's background, the line number's under a statuscolumn, and as wide, so the number column's
-- starts after.
function T.deleted_lines_have_the_sign_columns_background()
    local bases = {}
    for _, statuscolumn in ipairs({ "", "%#LineNr# %*%s%=%{v:lnum}%*  " }) do
        h.repo(h.lines(12), h.edit(h.lines(12), { [4] = false }))
        vim.wo.number, vim.wo.signcolumn, vim.wo.statuscolumn = true, "yes", statuscolumn
        local buf = h.open()
        h.flush()
        require("review.ui.render").settled()
        local sign = h.marks(buf, "review_deleted", 1, 12)[1][4].virt_lines[1][2]
        vim.wo.number, vim.wo.signcolumn, vim.wo.statuscolumn = false, "auto", ""
        table.insert(
            bases,
            { vim.fn.strdisplaywidth(sign[1]), type(sign[2]) == "table" and sign[2][1] }
        )
    end
    assert(
        vim.deep_equal(bases, { { 2, "SignColumn" }, { 2, "ReviewDeleteNr" } }),
        vim.inspect(bases)
    )
end

-- A statuscolumn with relative numbers measures narrower right after an edit, until the redraw.
function T.deleted_lines_keep_the_gutter_width_while_editing()
    h.repo(h.lines(20), h.lines(20))
    local buf = h.open()
    vim.wo.number, vim.wo.relativenumber = true, true
    vim.wo.statuscolumn = "%#LineNr# %*%s%=%{v:relnum?v:relnum:v:lnum}%*  "
    vim.cmd("redraw")
    h.keys("5Gdd")
    h.keys("u")
    local width = textoff()
    vim.cmd("normal! 5Gdd")
    require("review.ui.render").update(buf)
    local drawn = gutter(buf)
    vim.wo.number, vim.wo.relativenumber, vim.wo.statuscolumn = false, false, ""
    assert(drawn == width, ("gutter %d, window %d"):format(drawn, width))
end

-- Attached before the window first draws it, the gutter still has the width of the buffer shown before.
local function first_drawn_gutter(statuscolumn)
    h.repo(h.lines(2000), h.edit(h.lines(2000), { [3] = false }))
    vim.cmd("silent! %bwipeout!")
    vim.wo.number, vim.wo.relativenumber, vim.wo.statuscolumn = true, true, statuscolumn
    vim.cmd("redraw")
    assert(require("review.session").start("dev"))
    vim.cmd.edit("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    require("review.ui.render").attach(buf)
    local drawn = gutter(buf)
    h.flush()
    local width = textoff()
    vim.wo.number, vim.wo.relativenumber, vim.wo.statuscolumn = false, false, ""
    assert(drawn == width, ("first drawn with gutter %d, window %d"):format(drawn, width))
end

function T.deleted_lines_are_first_drawn_in_the_gutter_of_a_statuscolumn()
    first_drawn_gutter("%#LineNr# %*%s%=%{v:relnum?v:relnum:v:lnum}%*  ")
end

function T.deleted_lines_are_first_drawn_in_the_gutter_of_line_numbers()
    first_drawn_gutter("")
end

-- Like the review starting with longer files loaded but hidden behind a shorter one.
function T.a_hidden_buffer_attaches_with_a_statuscolumn()
    h.repo(h.lines(2000), h.edit(h.lines(2000), { [3] = false }))
    vim.cmd("silent! %bwipeout!")
    local hidden = vim.fn.bufadd("file.txt")
    vim.fn.bufload(hidden)
    vim.wo.statuscolumn = "%l "
    assert(require("review.session").start("dev"))
    local ok, err = pcall(require("review.ui.render").attach, hidden)
    vim.wo.statuscolumn = ""
    assert(ok, err)
end

function T.deleted_lines_follow_the_gutter_when_numbers_are_shown()
    h.repo(h.lines(20), h.lines(20))
    local buf = h.open()
    h.keys("5Gdd")
    vim.wo.number = true
    h.flush()
    local width = textoff()
    local drawn = gutter(buf)
    vim.wo.number = false
    assert(drawn == width, ("gutter %d, window %d"):format(drawn, width))
end

function T.deleted_lines_are_padded_to_the_edge_after_a_resize()
    h.repo(h.lines(5), h.lines(4))
    local buf = h.open()
    vim.o.columns = 260
    vim.cmd("redraw")
    require("review.ui.render").settled()
    local chunks = h.marks(buf, "review_deleted", 1, 5)[1][4].virt_lines[1]
    local width = vim.fn.strdisplaywidth(table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
    end, chunks)))
    vim.o.columns = 200
    assert(width >= 260, width)
end

-- Like markdown code blocks in some colorschemes.
function T.deleted_lines_keep_their_background_over_syntax_with_its_own()
    local keyword = vim.api.nvim_get_hl(0, { name = "@keyword.lua" })
    vim.api.nvim_set_hl(0, "@keyword.lua", { fg = "#ff0000", bg = "#00ff00" })
    h.repo({ "local x = 1", "keep" }, { "keep" })
    local buf = h.open()
    vim.bo[buf].filetype = "lua"
    require("review.ui.render").settled()
    local chunks = h.marks(buf, "review_deleted", 1, 1)[1][4].virt_lines[1]
    vim.api.nvim_set_hl(0, "@keyword.lua", keyword)
    vim.bo[buf].filetype = ""
    local groups = vim.iter(chunks):find(function(chunk)
        return type(chunk[2]) == "table" and chunk[2][2]:match("^@keyword")
    end)[2]
    local background = vim.api.nvim_get_hl(0, { name = groups[3] or "", link = false }).bg
    local delete = vim.api.nvim_get_hl(0, { name = "ReviewDelete", link = false }).bg
    assert(
        groups[#groups] ~= "@keyword.lua" and background == delete,
        vim.inspect({ groups, background, delete })
    )
end

function T.deleted_lines_are_highlighted_in_the_language_they_are_in()
    local block = { "# t", "", "```lua", "local x = {", "    y = 1,", "}", "```" }
    h.repo(block, h.edit(block, { [5] = false }))
    local buf = h.open()
    vim.bo[buf].filetype = "markdown"
    -- Which parses what is shown.
    vim.cmd.redraw()
    require("review.ui.render").settled()
    local chunks = h.marks(buf, "review_deleted", 1, #block)[1][4].virt_lines[1]
    vim.bo[buf].filetype = ""
    assert(
        vim.iter(chunks):any(function(chunk)
            return type(chunk[2]) == "table" and chunk[2][2]:match("%.lua$")
        end),
        vim.inspect(chunks)
    )
end

-- Inline markup is an injected language of its own on each line.
function T.deleted_markdown_lines_keep_their_inline_markup()
    local lines = { "# t", "", "some *italic* text", "", "end" }
    h.repo(lines, h.edit(lines, { [3] = false }))
    local buf = h.open()
    vim.bo[buf].filetype = "markdown"
    vim.cmd.redraw()
    require("review.ui.render").settled()
    local chunks = h.marks(buf, "review_deleted", 1, #lines)[1][4].virt_lines[1]
    vim.bo[buf].filetype = ""
    assert(
        vim.iter(chunks):any(function(chunk)
            return chunk[1] == "italic" and chunk[2][2] == "@markup.italic.markdown_inline"
        end),
        vim.inspect(chunks)
    )
end

-- The highlight of the chunk of a deleted line showing text.
local function deleted_highlight(buf, text, line_count)
    local chunks = h.marks(buf, "review_deleted", 1, line_count)[1][4].virt_lines[1]
    for _, chunk in ipairs(chunks) do
        if chunk[1]:find(text, 1, true) and type(chunk[2]) == "table" then
            return chunk[2][2], chunks
        end
    end
    return nil, chunks
end

function T.deleted_lines_are_highlighted_with_the_code_around_them()
    local lines = { "local t = {", "    f = function()", "        return 1", "    end,", "}" }
    h.repo(lines, h.edit(lines, { [2] = false }))
    local buf = h.open()
    vim.bo[buf].filetype = "lua"
    require("review.ui.render").settled()
    local name, chunks = deleted_highlight(buf, "f", #lines)
    vim.bo[buf].filetype = ""
    assert(name == "@function.lua", vim.inspect(chunks))
end

-- Like a tag opened at the top of an XML file.
function T.deleted_lines_are_highlighted_with_code_opened_far_above_them()
    local lines = { "--[[" }
    vim.list_extend(lines, vim.split(string.rep("a", 40), ""))
    vim.list_extend(lines, { "]]", "keep" })
    h.repo(lines, h.edit(lines, { [36] = false }))
    local buf = h.open()
    vim.bo[buf].filetype = "lua"
    require("review.ui.render").settled()
    local name, chunks = deleted_highlight(buf, "a", #lines)
    vim.bo[buf].filetype = ""
    assert(name == "@comment.lua", vim.inspect(chunks))
end

-- Also apart from each other.
function T.deleted_lines_are_highlighted_in_the_languages_injected_in_them()
    local lines = { 'vim.cmd("resize 10")', "local a = 1", 'vim.cmd("resize 20")', "local b = 2" }
    h.repo(lines, { lines[2], lines[4] })
    local buf = h.open()
    vim.bo[buf].filetype = "lua"
    require("review.ui.render").settled()
    local marks = h.marks(buf, "review_deleted", 1, #lines)
    local names = vim.tbl_map(function(mark)
        for _, chunk in ipairs(mark[4].virt_lines[1]) do
            if chunk[1] == "resize" and type(chunk[2]) == "table" then
                return chunk[2][2]
            end
        end
        return "none"
    end, marks)
    vim.bo[buf].filetype = ""
    assert(
        #names == 2 and names[1]:match("%.vim$") and names[2]:match("%.vim$"),
        vim.inspect(marks)
    )
end

function T.deleted_lines_are_highlighted_again_when_the_filetype_changes()
    h.repo({ "local x = 1", "keep" }, { "keep" })
    local buf = h.open()
    vim.bo[buf].filetype = "lua"
    require("review.ui.render").settled()
    local chunks = h.marks(buf, "review_deleted", 1, 1)[1][4].virt_lines[1]
    vim.bo[buf].filetype = ""
    assert(
        vim.iter(chunks):any(function(chunk)
            return type(chunk[2]) == "table" and chunk[2][2]:match("^@keyword")
        end),
        vim.inspect(chunks)
    )
end

-- With signcolumn=auto the first sign widens the gutter only once it is drawn, after the render.
function T.deleted_lines_follow_the_gutter_when_signs_widen_it()
    h.repo(h.lines(20), h.lines(20))
    vim.wo.number, vim.wo.signcolumn = true, "auto"
    local buf = h.open()
    local before = textoff()
    h.keys("5Gccx\27")
    h.flush()
    local width = textoff()
    local drawn = gutter(buf)
    vim.wo.number, vim.wo.signcolumn = false, "yes"
    assert(width > before, ("gutter did not widen: %d"):format(width))
    assert(drawn == width, ("gutter %d, window %d"):format(drawn, width))
end

function T.the_cursor_line_number_keeps_its_highlight_on_changed_lines()
    h.repo(h.lines(5), h.edit(h.lines(5), { [3] = "mod 3" }))
    vim.wo.cursorline, vim.wo.cursorlineopt = true, "number"
    local buf = h.open()
    local function number_at(line)
        vim.api.nvim_win_set_cursor(0, { line, 0 })
        require("review.ui.render").settled()
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
            if (mark[4].number_hl_group or ""):match("CursorNr$") then
                return mark[2] + 1, mark[4].number_hl_group
            end
        end
    end
    local changed_row, changed = number_at(3)
    local unchanged_row = number_at(1)
    vim.wo.cursorline, vim.wo.cursorlineopt = false, "both"
    local hl = vim.api.nvim_get_hl(0, { name = "ReviewAddCursorNr" })
    local cursor = vim.api.nvim_get_hl(0, { name = "CursorLineNr", link = false })
    local add = vim.api.nvim_get_hl(0, { name = "ReviewAddNr", link = false })
    assert(changed_row == 3 and changed == "ReviewAddCursorNr", tostring(changed))
    assert(unchanged_row == nil, "marked an unchanged line")
    assert(hl.fg == cursor.fg and hl.bg == add.bg, vim.inspect({ hl, cursor, add }))
end

function T.the_cursor_line_number_shows_only_in_its_window()
    h.repo(h.lines(12), h.edit(h.lines(12), { [3] = "mod 3", [5] = "mod 5", [10] = "mod 10" }))
    vim.wo.cursorline, vim.wo.cursorlineopt, vim.wo.number = true, "number", true
    -- Without colors, the number of a changed line looks like any other.
    vim.o.termguicolors = true
    vim.api.nvim_set_hl(0, "ReviewAddNr", { fg = "#0000ff", bg = "#00ff00" })
    vim.api.nvim_set_hl(0, "ReviewAddCursorNr", { fg = "#ff0000", bg = "#00ff00" })
    h.open()
    vim.cmd("normal! 3G")
    vim.cmd("split")
    vim.cmd("normal! 10G")
    require("review.ui.render").settled()
    vim.cmd("redraw!")
    -- The highlight of the number of the line in the window.
    local function number(win, line)
        local pos = vim.fn.screenpos(win, line, 1)
        return vim.fn.screenattr(pos.row, pos.col - 2)
    end
    local top, bottom = unpack(vim.api.nvim_tabpage_list_wins(0))
    local plain = number(top, 5)
    local seen = { number(top, 3), number(top, 10), number(bottom, 3), number(bottom, 10) }
    vim.cmd("only")
    vim.wo.cursorline, vim.wo.cursorlineopt, vim.wo.number = false, "both", false
    vim.o.termguicolors = false
    vim.cmd.highlight("clear")
    require("review.config").set_highlights()
    assert(
        seen[1] == plain and seen[4] == plain,
        "the other window's cursor line number shows: " .. vim.inspect(seen)
    )
    assert(
        seen[2] ~= plain and seen[3] ~= plain,
        "the cursor line number does not show: " .. vim.inspect(seen)
    )
end

function T.diagnostic_signs_on_changed_lines_get_the_review_background()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = "mod 10" }))
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_set_hl(0, "ReviewSignAdd", { fg = "#00ff00", bg = "#002200" })
    vim.api.nvim_set_hl(0, "ReviewSignLocalAdd", { fg = "#00ff00", bg = "#003300" })
    vim.api.nvim_set_hl(0, "DiagnosticSignError", { fg = "#ff0000" })
    local ns = vim.api.nvim_create_namespace("test_diagnostics")
    vim.api.nvim_set_hl(0, "ReviewAdd", { bg = "#004400" })
    vim.api.nvim_set_hl(0, "DiagnosticVirtualTextError", { fg = "#ff0000", bg = "#110000" })
    vim.diagnostic.config({ signs = true, virtual_text = true }, ns)
    local error = vim.diagnostic.severity.ERROR
    vim.diagnostic.set(ns, buf, {
        { lnum = 9, col = 0, message = "changed", severity = error },
        { lnum = 1, col = 0, message = "unchanged", severity = error },
    })
    local function groups()
        local found = {}
        local sign_ns = vim.diagnostic.get_namespace(ns).user_data.sign_ns
        for _, mark in
            ipairs(vim.api.nvim_buf_get_extmarks(buf, sign_ns, 0, -1, { details = true }))
        do
            found[mark[2] + 1] = mark[4].sign_hl_group
        end
        return found
    end
    local function texts(line)
        local virt_ns = vim.diagnostic.get_namespace(ns).user_data.virt_text_ns
        local mark = vim.api.nvim_buf_get_extmarks(
            buf,
            virt_ns,
            { line - 1, 0 },
            { line - 1, -1 },
            { details = true }
        )[1]
        return vim.tbl_map(function(chunk)
            return chunk[2] or "none"
        end, mark[4].virt_text)
    end
    local virt = texts(10)
    local signs = groups()
    local hl = vim.api.nvim_get_hl(0, { name = signs[10] })
    local ok = signs[2] == "DiagnosticSignError" and hl.fg == 0xff0000 and hl.bg == 0x002200
    h.keys("2GAx")
    local edited = groups()
    local local_bg = vim.api.nvim_get_hl(0, { name = edited[2] }).bg
    h.keys("u")
    local undone = groups()
    require("review").stop()
    local stopped = groups()
    local stopped_virt = texts(10)
    vim.diagnostic.reset(ns)
    assert(ok, vim.inspect({ signs, hl }))
    assert(local_bg == 0x003300, vim.inspect(edited))
    assert(undone[2] == "DiagnosticSignError" and undone[10] == signs[10], vim.inspect(undone))
    assert(
        stopped[2] == "DiagnosticSignError" and stopped[10] == "DiagnosticSignError",
        vim.inspect(stopped)
    )
    for _, group in ipairs(virt) do
        assert(
            vim.api.nvim_get_hl(0, { name = group, link = false }).bg == 0x004400,
            vim.inspect(virt)
        )
    end
    assert(vim.tbl_contains(stopped_virt, "DiagnosticVirtualTextError"), vim.inspect(stopped_virt))
    assert(
        vim.api.nvim_get_hl(0, { name = virt[#virt], link = false }).fg == 0xff0000,
        vim.inspect(virt)
    )
end

-- A colorscheme clears every group, the combined ones too.
function T.diagnostic_signs_on_changed_lines_keep_the_background_after_a_colorscheme()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = "mod 10" }))
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    local ns = vim.api.nvim_create_namespace("test_diagnostics")
    vim.diagnostic.config({ signs = true }, ns)
    vim.diagnostic.set(ns, buf, { { lnum = 9, col = 0, message = "changed" } })
    vim.cmd.colorscheme("default")
    local sign_ns = vim.diagnostic.get_namespace(ns).user_data.sign_ns
    local mark = vim.api.nvim_buf_get_extmarks(buf, sign_ns, 0, -1, { details = true })[1]
    local hl = vim.api.nvim_get_hl(0, { name = mark[4].sign_hl_group, link = false })
    local fg = vim.api.nvim_get_hl(0, { name = "DiagnosticSignError", link = false }).fg
    local bg = vim.api.nvim_get_hl(0, { name = "ReviewSignAdd", link = false }).bg
    vim.diagnostic.reset(ns)
    require("review").stop()
    assert(fg and hl.fg == fg and hl.bg == bg, vim.inspect({ mark[4].sign_hl_group, hl }))
end

function T.diagnostic_virtual_lines_on_changed_lines_get_the_review_background()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = "mod 10" }))
    h.review("file.txt")
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_set_hl(0, "ReviewAdd", { bg = "#004400" })
    vim.api.nvim_set_hl(0, "DiagnosticVirtualLinesError", { fg = "#ff0000" })
    local ns = vim.api.nvim_create_namespace("test_virtual_lines")
    vim.diagnostic.config({ virtual_lines = true, virtual_text = false }, ns)
    vim.diagnostic.set(
        ns,
        buf,
        { { lnum = 9, col = 0, message = "changed", severity = vim.diagnostic.severity.ERROR } }
    )
    local function chunks()
        local virt_ns = vim.diagnostic.get_namespace(ns).user_data.virt_lines_ns
        local mark = vim.api.nvim_buf_get_extmarks(buf, virt_ns, 0, -1, { details = true })[1]
        return mark[4].virt_lines, mark[4].virt_lines_leftcol
    end
    local changed, leftcol = chunks()
    require("review.ui.diagnostics").apply(buf)
    local shown_again = #chunks()[1]
    require("review").stop()
    local stopped, stopped_leftcol = chunks()
    vim.diagnostic.reset(ns)
    assert(leftcol and not stopped_leftcol, "gutter not drawn in")
    for _, line in ipairs(changed) do
        assert(
            vim.startswith(line[2][1], h.sign(false)) and h.top_group(line[2][2]) == "ReviewSignAdd",
            vim.inspect(line)
        )
        -- After the gutter, whose number column has the line number's background.
        assert(line[3][2] == "ReviewAddNr", vim.inspect(line))
        for i = 4, #line do
            local hl = vim.api.nvim_get_hl(0, { name = line[i][2], link = false })
            assert(hl.bg == 0x004400, vim.inspect(changed))
        end
        assert(line[#line][1]:match("^ +$"), "not padded")
    end
    assert(shown_again == #changed[1], "padded twice")
    for _, line in ipairs(stopped) do
        for _, chunk in ipairs(line) do
            assert(not (chunk[2] or ""):match("^Review"), vim.inspect(stopped))
        end
    end
end

-- Set for buffer 0, which the handlers get as it is.
function T.diagnostics_set_for_the_current_buffer_get_the_review_background()
    h.repo(h.lines(12), h.edit(h.lines(12), { [10] = "mod 10" }))
    h.review("file.txt")
    local ns = vim.api.nvim_create_namespace("test_current_buffer")
    vim.diagnostic.config({ virtual_lines = true, virtual_text = false }, ns)
    vim.diagnostic.set(ns, 0, { { lnum = 9, col = 0, message = "changed", severity = 1 } })
    local virt_ns = vim.diagnostic.get_namespace(ns).user_data.virt_lines_ns
    local mark = vim.api.nvim_buf_get_extmarks(0, virt_ns, 0, -1, { details = true })[1]
    vim.diagnostic.reset(ns)
    require("review").stop()
    assert(mark and mark[4].virt_lines_leftcol, "gutter not drawn in")
end

function T.binary_files_are_not_rendered()
    h.repo(h.lines(3), h.lines(4))
    h.commit({ ["binary.bin"] = "a\0b" })
    h.write("binary.bin", "c\0d")
    h.open()
    vim.cmd.edit("binary.bin")
    local buf = vim.api.nvim_get_current_buf()
    require("review.ui.render").attach(buf)
    assert(not require("review.ui.render").first_hunk(buf), "attached")
    assert(#h.marks(buf, "review", 1, 2) == 0, "has marks")
end

function T.untracked_files_show_every_line_as_added_locally()
    h.repo(h.lines(3), h.lines(4))
    h.write("untracked.txt", { "new", "lines" })
    h.open()
    vim.cmd.edit("untracked.txt")
    local buf = vim.api.nvim_get_current_buf()
    require("review.ui.render").attach(buf)
    local marks = h.marks(buf, "review", 1, 2)
    assert(#marks == 1 and marks[1][2] == 0 and marks[1][4].end_row == 1, vim.inspect(marks))
    assert(marks[1][4].line_hl_group == "ReviewLocalAdd", vim.inspect(marks))
end

-- Read with dos line endings, so the buffer has none of the carriage returns git has.
function T.crlf_files_only_show_the_changed_line()
    h.repo("a\r\nb\r\nc\r\n", "a\r\nchanged\r\nc\r\n")
    local buf = h.open()
    assert(vim.bo[buf].fileformat == "dos", vim.bo[buf].fileformat)
    local signed = vim.tbl_map(function(mark)
        return { mark[2], mark[4].end_row }
    end, h.marks(buf, "review", 1, 3))
    assert(vim.deep_equal(signed, { { 1, 1 } }), vim.inspect(signed))
end

-- Read without its byte order mark, which git keeps.
function T.a_byte_order_mark_does_not_change_the_first_line()
    local bom = "\239\187\191"
    h.repo(bom .. "a\nb\nc\n", bom .. "a\nchanged\nc\n")
    local buf = h.open()
    assert(vim.bo[buf].bomb, "no bomb")
    local signed = vim.tbl_map(function(mark)
        return { mark[2], mark[4].end_row }
    end, h.marks(buf, "review", 1, 3))
    assert(vim.deep_equal(signed, { { 1, 1 } }), vim.inspect(signed))
end

function T.hunk_jumps_stop_at_the_first_and_last_hunk()
    h.repo(h.lines(30), h.edit(h.lines(30), { [5] = "mod 5", [15] = "mod 15", [25] = "mod 25" }))
    h.open()
    local function jump(keys)
        vim.cmd("normal " .. keys)
        return vim.fn.line(".")
    end
    vim.cmd("normal! 1G")
    local next, prev = h.key("next_hunk"), h.key("prev_hunk")
    local lines =
        { jump(next), jump(next), jump(next), jump(next), jump(prev), jump(prev), jump(prev) }
    assert(vim.deep_equal(lines, { 5, 15, 25, 25, 15, 5, 5 }), vim.inspect(lines))
end

function T.hunk_jumps_take_a_count()
    h.repo(h.lines(30), h.edit(h.lines(30), { [5] = "mod 5", [15] = "mod 15", [25] = "mod 25" }))
    h.open()
    vim.cmd("normal! 1G")
    vim.cmd("normal 2" .. h.key("next_hunk"))
    local forward = vim.fn.line(".")
    vim.cmd("normal 5" .. h.key("next_hunk"))
    local past_last = vim.fn.line(".")
    vim.cmd("normal 2" .. h.key("prev_hunk"))
    local back = vim.fn.line(".")
    assert(
        vim.deep_equal({ forward, past_last, back }, { 15, 25, 5 }),
        vim.inspect({ forward, past_last, back })
    )
end

-- An error in a callback stops the review once, instead of on every event after.
function T.an_error_stops_the_review_with_a_message()
    h.repo(h.lines(5), h.lines(6))
    h.review("file.txt")
    local diagnostics = require("review.ui.diagnostics")
    local apply, notify, messages = diagnostics.apply, vim.notify, {}
    diagnostics.apply = function()
        error("broken")
    end
    vim.notify = function(message)
        table.insert(messages, message)
    end
    vim.cmd("doautocmd TextChanged")
    h.flush()
    diagnostics.apply, vim.notify = apply, notify
    local active = require("review").active()
    require("review").stop()
    assert(
        not active and #messages == 1 and messages[1]:find("broken"),
        vim.inspect({ active, messages })
    )
end

-- Starting the review notifies why it cannot, as a warning, which unlike an error does not fail the command.
local function warning(ref)
    local notify, notified = vim.notify, {}
    vim.notify = function(message, level)
        notified = { message, level }
    end
    require("review").start(ref)
    vim.notify = notify
    assert(notified[2] == vim.log.levels.WARN, vim.inspect(notified))
    return notified[1]
end

function T.an_invalid_ref_keeps_the_review()
    h.repo(h.lines(3), h.lines(4))
    h.review()
    local message = warning("nope")
    local session = require("review.session")
    local ref, open = session.base_ref, require("review.ui.panel").is_open()
    require("review").stop()
    assert(ref == "dev" and open, vim.inspect({ ref, open }))
    assert(message == "Cannot review against nope: Not a valid object name nope", message)
end

function T.a_ref_without_shared_history_says_so()
    h.repo(h.lines(3), h.lines(4))
    h.git("checkout", "-q", "--orphan", "unrelated")
    h.git("commit", "-qm", "unrelated")
    require("review").stop()
    local message = warning("dev")
    assert(not require("review").active(), "started")
    assert(message == "HEAD shares no history with dev", message)
end

-- Edits diff only the lines around them, which must give the hunks a full diff gives, or with repeated lines, where
-- hunks can shift, ones that still turn the old text into the new.
function T.diffing_only_the_edited_lines_matches_a_full_diff()
    local Diff = require("review.data.diff")
    local render = require("review.ui.render")
    math.randomseed(1)
    for _, repeated in ipairs({ false, true }) do
        local function line(i)
            return repeated and ({ "", "end", "}", "a" })[math.random(4)]
                or "line " .. i .. " " .. math.random()
        end
        local base = {}
        for i = 1, 150 do
            base[i] = line(i)
        end
        h.repo(base, h.edit(base, { [10] = "committed", [80] = false, [120] = { "x", "y" } }))
        local buf = h.open()
        local buffer = require("review.ui.buffer").get(buf)
        for step = 1, 200 do
            local count = vim.api.nvim_buf_line_count(buf)
            local first = math.random(0, count)
            local last = math.min(first + math.random(0, 3), count)
            local added = {}
            for i = 1, math.random(0, 3) do
                added[i] = line(step * 10 + i)
            end
            vim.api.nvim_buf_set_lines(buf, first, last, false, added)
            render.update(buf)
            local full = Diff.new(buffer.from_base.old_text, buffer.current)
            if not repeated then
                assert(vim.deep_equal(buffer.from_base.hunks, full.hunks), "step " .. step)
            end
            -- The old lines outside the hunks, which must be the new ones outside them.
            local old, new = buffer.from_base.old_text, buffer.current
            local old_line, new_line = 1, 1
            for _, hunk in
                ipairs(vim.list_extend(vim.deepcopy(buffer.from_base.hunks), {
                    {
                        old_start = old:line_count(),
                        old_count = 0,
                        new_start = new:line_count(),
                        new_count = 0,
                    },
                }))
            do
                local old_first = hunk.old_count > 0 and hunk.old_start or hunk.old_start + 1
                while old_line < old_first do
                    assert(
                        old:line(old_line) == new:line(new_line),
                        "step " .. step .. " line " .. new_line
                    )
                    old_line, new_line = old_line + 1, new_line + 1
                end
                old_line, new_line = old_line + hunk.old_count, new_line + hunk.new_count
            end
        end
    end
end

return T
