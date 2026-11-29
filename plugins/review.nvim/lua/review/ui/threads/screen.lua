-- Where a window's lines and their virtual lines are on the screen, and scrolling them to a row.
local M = {}

-- The first and last screen rows, from 0, of the window's text.
function M.text_rows(winid)
    local info = vim.fn.getwininfo(winid)[1]
    local first = info.winrow - 1 + info.winbar
    return first, first + info.height - 1
end

-- The screen row, from 0, of a row of the line's virtual lines, past its wrapped rows. Past the window's text rows
-- when the row is scrolled off them, nil when the line is further off above. Floats are placed on the editor by it,
-- as Neovim misplaces floats opened on windows not at the left, by bufpos or not. From the window's view rather than
-- screenpos, which waits for a redraw after scrolling.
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

-- Scrolls the window to put the row of the line's virtual lines at the window's row, from 0, as near as it goes.
-- Set as a view, as Ctrl-y jumps past virtual lines above the top line once they fill the window.
function M.scroll_to(winid, line, mark_row, window_row)
    local line_rows =
        vim.api.nvim_win_text_height(winid, { start_row = line - 1, end_row = line - 1 })
    local fill = vim.api.nvim_win_text_height(winid, { start_row = line, end_row = line }).fill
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
    local last_line = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(winid))
    vim.api.nvim_win_call(winid, function()
        if line_top >= 0 or line == last_line then
            line_top = math.max(line_top, 0)
            -- The line shows, the rows above it scrolled in.
            vim.fn.winrestview({ topline = line, topfill = 0, lnum = line })
            if line_top > 0 then
                vim.cmd("normal! " .. line_top .. vim.keycode("<C-y>"))
            end
            return
        end
        vim.fn.winrestview({ topline = line + 1, topfill = math.max(topfill, 0), lnum = line + 1 })
        if topfill < 0 then
            vim.cmd("normal! " .. -topfill .. vim.keycode("<C-e>"))
        end
    end)
end

return M
