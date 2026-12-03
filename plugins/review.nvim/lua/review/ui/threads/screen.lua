-- Where a window's lines and their virtual lines are on the screen, and scrolling them to a row.
local M = {}

-- The first and last screen rows, from 0, of the window's text.
function M.text_rows(winid)
    local info = vim.fn.getwininfo(winid)[1]
    local first = info.winrow - 1 + info.winbar
    return first, first + info.height - 1
end

-- The screen row, from 0, of a row of the line's virtual lines, nil when the line is off above. Floats are placed
-- by it, as Neovim misplaces floats on windows not at the left, and screenpos waits for a redraw.
function M.row(winid, line, mark_row)
    local view = vim.api.nvim_win_call(winid, vim.fn.winsaveview)
    local function fill_above(lnum)
        return vim.api.nvim_win_text_height(winid, { start_row = lnum - 1, end_row = lnum - 1 }).fill
    end
    -- Scrolled off the top into the line's virtual lines, which are the first above the next line.
    if line == view.topline - 1 then
        return M.text_rows(winid) + mark_row - 1 - (fill_above(line + 1) - view.topfill)
    elseif line < view.topline then
        return nil
    end
    -- From the top line's rows shown, to the line's last, without its virtual lines below.
    local rows = vim.api.nvim_win_text_height(
        winid,
        { start_row = view.topline - 1, end_row = line - 1 }
    ).all
    return M.text_rows(winid) + rows - (fill_above(view.topline) - view.topfill) - 1 + mark_row
end

-- Scrolls the window so the line's first row is the window's row, from 0, as near as whole lines above allow. By
-- rows, as Ctrl-y scrolls a wrapped line's rows at once.
local function show_line_at(winid, line, line_top)
    local function height(lnum)
        return vim.api.nvim_win_text_height(winid, { start_row = lnum - 1, end_row = lnum - 1 })
    end
    local topline, topfill, rows_above = line, 0, 0
    while true do
        local fill = height(topline).fill
        if rows_above + fill >= line_top or topline == 1 then
            topfill = math.min(line_top - rows_above, fill)
            break
        end
        rows_above = rows_above + fill
        local above = height(topline - 1)
        local text_rows = above.all - above.fill
        -- Lines show whole, so the one above shows only when that puts the line nearer.
        if rows_above + text_rows - line_top > line_top - rows_above then
            topfill = fill
            break
        end
        rows_above, topline = rows_above + text_rows, topline - 1
        if rows_above >= line_top then
            break
        end
    end
    vim.api.nvim_win_call(winid, function()
        vim.fn.winrestview({ topline = topline, topfill = topfill })
    end)
end

-- Scrolls the window to put the row of the line's virtual lines at the window's row, from 0, as near as it goes.
-- Set as a view, as Ctrl-y jumps past virtual lines above the top line once they fill the window.
function M.scroll_to(winid, line, mark_row, window_row)
    local line_rows =
        vim.api.nvim_win_text_height(winid, { start_row = line - 1, end_row = line - 1 })
    local last_line = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(winid))
    -- The virtual lines under it, above the next line, or after the last, which count only to the buffer's end.
    local fill = line < last_line
            and vim.api.nvim_win_text_height(winid, { start_row = line, end_row = line }).fill
        or vim.api.nvim_win_text_height(winid, { start_row = line - 1 }).all - line_rows.all
    local line_top = window_row - mark_row - (line_rows.all - line_rows.fill) + 1
    local topfill = window_row - mark_row + 1 + fill
    local height = vim.api.nvim_win_get_height(winid)
    local most = math.min(fill, height - 1)
    -- Past the most, the row is either higher with the most, or lower with the line at the top: the nearer in the
    -- window.
    if topfill > most and line_top < 0 then
        local higher = window_row - (topfill - most)
        local lower = mark_row + line_rows.all - line_rows.fill - 1
        if higher >= 0 and (lower > height - 1 or window_row - higher <= lower - window_row) then
            topfill = most
        else
            line_top = 0
        end
    end
    vim.api.nvim_win_call(winid, function()
        if line_top >= 0 or line == last_line then
            -- The line shows, the rows above it scrolled in.
            vim.fn.winrestview({ topline = line, topfill = 0, lnum = line })
            return show_line_at(winid, line, math.max(line_top, 0))
        end
        vim.fn.winrestview({ topline = line + 1, topfill = math.max(topfill, 0), lnum = line + 1 })
        if topfill < 0 then
            vim.cmd("normal! " .. -topfill .. vim.keycode("<C-e>"))
        end
    end)
end

local function height(winid, lnum)
    return vim.api.nvim_win_text_height(winid, { start_row = lnum - 1, end_row = lnum - 1 })
end

-- The screen rows from the buffer's start to the window's top, virtual lines too.
function M.top_row(winid)
    local view = vim.api.nvim_win_call(winid, vim.fn.winsaveview)
    local before = { start_row = 0, end_row = view.topline - 2 }
    local above = view.topline > 1 and vim.api.nvim_win_text_height(winid, before).all or 0
    return above + height(winid, view.topline).fill - view.topfill
end

-- The screen row, from 0, of the line's first row of text.
function M.line_row(winid, line)
    local rows = height(winid, line)
    return M.row(winid, line, 0) - (rows.all - rows.fill - 1)
end

-- What is on the window's row, from 0: a line, and with a row of its virtual lines, from 1, when on them.
function M.at_row(winid, row)
    local view = vim.api.nvim_win_call(winid, vim.fn.winsaveview)
    -- The virtual lines above the top line still showing are the line before's.
    if row < view.topfill then
        return view.topline - 1, height(winid, view.topline).fill - view.topfill + row + 1
    end
    local last, at = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(winid)), view.topfill
    for line = view.topline, last - 1 do
        local rows = height(winid, line)
        at = at + rows.all - rows.fill
        if row < at then
            return line
        end
        local fill = height(winid, line + 1).fill
        if row < at + fill then
            return line, row - at + 1
        end
        at = at + fill
    end
    return last
end

-- Where these put the cursor's row, like a line's.
M.places = {
    zz = "middle",
    ["z."] = "middle",
    zt = "top",
    ["z<CR>"] = "top",
    zb = "bottom",
    ["z-"] = "bottom",
}

-- The window's row, from 0, the place is at.
function M.place_row(winid, place)
    local height = vim.api.nvim_win_get_height(winid)
    return ({ top = 0, middle = math.floor((height - 1) / 2), bottom = height - 1 })[place]
end

-- Like the key, but counting the virtual lines above the cursor's line, which Neovim's zz miscounts after a wrapped
-- line. With a count it goes to that line first, like the key.
local function place_cursor(key)
    local winid, count = vim.api.nvim_get_current_win(), vim.v.count
    if count > 0 then
        vim.api.nvim_win_set_cursor(winid, { math.min(count, vim.fn.line("$")), 0 })
    end
    local line, place = vim.fn.line("."), M.places[key]
    local rows = vim.api.nvim_win_text_height(winid, { start_row = line - 1, end_row = line - 1 })
    local text_rows = rows.all - rows.fill
    local cursor_row = 0
    if vim.wo[winid].wrap then
        local width = vim.api.nvim_win_get_width(winid) - vim.fn.getwininfo(winid)[1].textoff
        cursor_row =
            math.min(math.floor((vim.fn.virtcol(".") - 1) / math.max(width, 1)), text_rows - 1)
    end
    local row_in_line = place == "bottom" and text_rows - 1 or place == "top" and 0 or cursor_row
    show_line_at(winid, line, math.max(M.place_row(winid, place) - row_in_line, 0))
    -- These also go to the first character, like Neovim's.
    if key == "z<CR>" or key == "z." or key == "z-" then
        vim.cmd("normal! ^")
    end
end

-- Whether each scrolls down, by half a window of screen rows.
M.half_pages = { ["<C-d>"] = true, ["<C-u>"] = false }
M.scrolls = { ["<C-e>"] = true, ["<C-y>"] = false }
-- Like j, which cannot leave the last line to step into the thread under it.
M.downs = { j = true, ["<Down>"] = true }

-- Maps the keys in the code's buffer, once.
function M.map_code_keys(bufnr)
    if vim.b[bufnr].review_place_keys then
        return
    end
    vim.b[bufnr].review_place_keys = true
    for key in pairs(M.places) do
        vim.keymap.set("n", key, function()
            place_cursor(key)
        end, { buffer = bufnr })
    end
    for key, down in pairs(M.half_pages) do
        vim.keymap.set("n", key, function()
            require("review.ui.threads.session").half_page(down)
        end, { buffer = bufnr })
    end
    for key, down in pairs(M.scrolls) do
        vim.keymap.set("n", key, function()
            require("review.ui.threads.session").scroll_code(down)
        end, { buffer = bufnr })
    end
    for key in pairs(M.downs) do
        vim.keymap.set("n", key, function()
            require("review.ui.threads.session").down()
        end, { buffer = bufnr })
    end
end

function M.unmap_code_keys(bufnr)
    if vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].review_place_keys then
        vim.b[bufnr].review_place_keys = nil
        for key in pairs(vim.tbl_extend("force", {}, M.places, M.half_pages, M.scrolls, M.downs)) do
            pcall(vim.keymap.del, "n", key, { buffer = bufnr })
        end
    end
end

return M
