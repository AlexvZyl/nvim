-- Session is the thread the cursor is in: a window over one of its sections, a comment, the reply or the buttons, at a time.
local Button = require("shared.button")
local Drafts = require("review.forge.drafts")
local layout = require("review.ui.threads.layout")
local marks = require("review.ui.threads.marks")
local screen = require("review.ui.threads.screen")
local state = require("review.forge.state")

---@class review.Session
---@field parent integer The code's window it is over
---@field bufnr integer The code's buffer
---@field line integer The thread's line
---@field thread review.Thread
---@field comment integer|"buttons"|nil The section's comment index, "buttons" for actions, nil for the reply
---@field button string? Selected button id when comment == "buttons"
---@field buttons_buf integer? Scratch buffer for the buttons row
---@field buf integer The section's buffer
---@field winid integer
---@field rail table A shared.cell over the rail's cell, which smoothscroll's <<< covers on the top row
---@field drawn_rows integer? The rows its virtual lines keep for the window
---@field dirty boolean? Whether its section was changed when last drawn
---@field placeholder string|false? The placeholder shown over its section
---@field leave_autocmd integer? Closes it once the cursor leaves it
---@field selected boolean? Whether its section is the text i goes to, for the icon in its column
---@field window_options table<string, any> Its window's options, put back after :set
local Session = {}
-- The rail and its spaces before a section's text, which its window covers too, drawing the rail itself.
local gutter = 3
Session.__index = Session

local augroup = vim.api.nvim_create_augroup("review_thread_session", { clear = true })
local placeholder_namespace = vim.api.nvim_create_namespace("review_input_placeholder")
local button_namespace = vim.api.nvim_create_namespace("review_thread_buttons")

-- Puts the cursor on the line of the window, without stepping into a thread for it.
local function go_to_line(winid, line)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    line = math.max(math.min(line, vim.api.nvim_buf_line_count(bufnr)), 1)
    vim.api.nvim_set_current_win(winid)
    vim.api.nvim_win_set_cursor(winid, { line, vim.api.nvim_win_get_cursor(winid)[2] })
    state.cursors[winid] = state.cursor_at(winid, line)
end

-- The thread's first section: its first comment, or the reply without comments.
local function first_section(thread)
    return #thread.comments > 0 and 1 or nil
end

local function reply_shown(thread, comment)
    return #thread.comments == 0
        or comment == nil
        or state.drafts:draft(thread) ~= nil
        or state.drafts:is_sending(Drafts.key(thread))
end

local function last_section(thread)
    local buttons = layout.buttons(thread, reply_shown(thread, false))
    return #buttons > 0 and "buttons" or nil
end

-- Drops new threads with nothing written or sending, once not open. Later, so going from one to another keeps them.
function Session.forget_unused()
    vim.schedule(state.guarded(function()
        local open = state.open_thread
        local kept = vim.tbl_filter(function(thread)
            return (open and open.thread.id == thread.id) or state.drafts:any(thread)
        end, state.new_threads)
        if #kept ~= #state.new_threads then
            state.new_threads = kept
            marks.mark_all()
        end
    end))
end

-- Sections

function Session:buttons()
    return layout.buttons(self.thread, reply_shown(self.thread, self.comment))
end

function Session:ensure_button()
    local buttons = self:buttons()
    for _, button in ipairs(buttons) do
        if button.id == self.button then
            return buttons
        end
    end
    self.button = buttons[1] and buttons[1].id or nil
    return buttons
end

function Session:draw_buttons()
    local buttons = self:ensure_button()
    if not (self.buttons_buf and vim.api.nvim_buf_is_valid(self.buttons_buf)) then
        self.buttons_buf = vim.api.nvim_create_buf(false, true)
        vim.bo[self.buttons_buf].bufhidden = "hide"
    end
    local text_group = self.thread.resolved and "ReviewThreadResolved" or "ReviewThreadText"
    local row = Button.row(buttons, {
        selected = self.button,
        edges = require("review.config").options.forge.button_edges,
        group = "ReviewThreadButton",
        selected_group = "ReviewThreadButtonSelected",
        gap_group = text_group,
    })
    Button.write(self.buttons_buf, button_namespace, row)
    return self.buttons_buf, row
end

-- Whether the comment of the index is ours to edit, the reply too.
function Session:editable(comment)
    if comment == "buttons" then
        return false
    end
    local author = state.integration and state.integration.author
    return comment == nil or self.thread.comments[comment].author == author
end

-- The section next to it down or up, nil for the reply, "buttons" for actions, and whether there is one.
function Session:neighbour(down, comment)
    local count = #self.thread.comments
    local has_reply = reply_shown(self.thread, comment)
    local has_buttons = #layout.buttons(self.thread, has_reply) > 0
    if down then
        if type(comment) == "number" then
            if comment < count then
                return true, comment + 1
            elseif has_reply then
                return true, nil
            elseif has_buttons then
                return true, "buttons"
            end
            return false
        elseif comment == nil then
            if has_buttons then
                return true, "buttons"
            end
            return false
        end
        return false
    end
    if comment == "buttons" then
        if has_reply then
            return true, nil
        elseif count > 0 then
            return true, count
        end
        return false
    end
    local index = (comment or count + 1) - 1
    return index >= 1, index
end

-- The editable section i goes to: this one, else the nearest, down first, the reply as the last.
function Session:nearest_editable()
    local comment, count = self.comment, #self.thread.comments
    if comment == "buttons" then
        return nil
    end
    if self:editable(comment) then
        return comment
    end
    for distance = 1, count do
        for _, index in ipairs({ comment + distance, comment - distance }) do
            if index == count + 1 then
                return nil
            elseif self.thread.comments[index] and self:editable(index) then
                return index
            end
        end
    end
end

-- What the layout draws for it: the section the window is over, the one marked selected, and whether it is full
-- width, as written text wraps at the most.
function Session:active()
    local selected = self.comment ~= "buttons" and (self:nearest_editable() or "reply") or nil
    return {
        section = self.comment or "reply",
        selected = selected,
        button = self.comment == "buttons" and self.button or nil,
        full = self:editable(self.comment),
    }
end

-- The rail of its thread under its line, and where the section's text is in it.
function Session:text_rect()
    local rail = marks.rail_of(self.bufnr, self.line, self.thread)
    return rail and marks.text_of(rail, self.comment), rail
end

-- Whether the insert cursor after its line's end is on a row of its own, as the line fills its last row.
function Session:cursor_wraps()
    if
        vim.api.nvim_get_current_win() ~= self.winid
        or vim.api.nvim_get_mode().mode:sub(1, 1) ~= "i"
    then
        return false
    end
    local lnum, col = unpack(vim.api.nvim_win_get_cursor(self.winid))
    local line = vim.api.nvim_buf_get_lines(self.buf, lnum - 1, lnum, false)[1]
    if line == "" or col < #line then
        return false
    end
    local range = { start_row = lnum - 1, end_row = lnum - 1 }
    local first = self:row_start(lnum, vim.api.nvim_win_text_height(self.winid, range).all - 1)
    local width = vim.api.nvim_win_get_width(self.winid) - gutter
    return vim.fn.strdisplaywidth(line:sub(first + 1)) >= width
end

-- The rows its window shows the text on, wrapped, with the cursor's, nil before it opens.
function Session:rows()
    if self.comment == "buttons" then
        return self.winid and vim.api.nvim_win_is_valid(self.winid) and 1 or nil
    end
    return self.winid
        and vim.api.nvim_win_is_valid(self.winid)
        and vim.api.nvim_win_text_height(self.winid).all + (self:cursor_wraps() and 1 or 0)
end

function Session:text()
    return table.concat(vim.api.nvim_buf_get_lines(self.buf, 0, -1, false), "\n")
end

-- Buffers

-- The section's buffer: its draft's when ours, buttons' scratch buffer, else its comment as it is.
function Session:section_buffer()
    if self.comment == "buttons" then
        return (self:draw_buttons())
    end
    return state.drafts:buffer(self.thread, self.comment, not self:editable(self.comment))
end

-- Over an empty reply, Reply, and over an emptied comment, Deleted, like the thread shows them.
function Session:mark_placeholder()
    local text = self:editable(self.comment) and self:text()
    local placeholder = text
        and (
            (self.comment and vim.trim(text) == "" and "Deleted")
            or (not self.comment and text == "" and "Reply")
        )
    if placeholder == self.placeholder then
        return
    end
    self.placeholder = placeholder
    vim.api.nvim_buf_clear_namespace(self.buf, placeholder_namespace, 0, -1)
    if placeholder then
        vim.api.nvim_buf_set_extmark(self.buf, placeholder_namespace, 0, 0, {
            virt_text = {
                {
                    placeholder,
                    {
                        self.thread.resolved and "ReviewThreadResolved" or "ReviewThreadText",
                        "ReviewThreadPlaceholder",
                    },
                },
            },
            virt_text_pos = "overlay",
        })
    end
end

-- Shows the section's buffer in the window, with its keys and options.
function Session:mount(buf)
    self.buf, self.placeholder = buf, nil
    vim.api.nvim_win_set_buf(self.winid, buf)
    self.window_options = {
        -- Against :set, like a toggle of relative numbers, which option_set puts back. Numbers on, as then the
        -- statuscolumn is numberwidth wide from the start, not only once drawn, so its rows count right at once.
        number = true,
        numberwidth = gutter,
        relativenumber = false,
        -- The rail and its spaces, drawn by column(), so smoothscroll's <<< goes there rather than over the text,
        -- where NonText hides it.
        statuscolumn = "%{%v:lua.require'review.ui.threads.session'.column()%}",
        wrap = true,
        linebreak = true,
        showbreak = "NONE",
        breakindent = false,
        scrolloff = 0,
        smoothscroll = true,
        foldcolumn = "0",
        signcolumn = "no",
        -- The rail on the cursor's row past the text, which column() does not draw.
        fillchars = "eob:" .. layout.cell(require("review.config").options.forge.rail.left),
        -- LineNr under column(), whose rail and icon have no background of their own.
        winhighlight = self.thread.resolved and table.concat({
            "Normal:ReviewThreadResolved",
            "NormalFloat:ReviewThreadResolved",
            "LineNr:ReviewThreadResolved",
            "EndOfBuffer:ReviewThreadResolvedRail",
            "NonText:ReviewThreadHidden",
        }, ",") or table.concat({
            "Normal:ReviewThreadText",
            "NormalFloat:ReviewThreadText",
            "LineNr:ReviewThread",
            "EndOfBuffer:ReviewThreadRail",
            "NonText:ReviewThreadHidden",
        }, ","),
    }
    for name, value in pairs(self.window_options) do
        vim.wo[self.winid][0][name] = value
    end
    -- Once, as the buffers are kept.
    if not vim.b[buf].review_thread_keys then
        vim.b[buf].review_thread_keys = true
        Session.map(buf, not self:editable(self.comment), self.comment == "buttons")
        -- While typing only as it needs, after it in full, as TextChanged does not fire for what TextChangedI did.
        vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave" }, {
            group = augroup,
            buf = buf,
            callback = state.guarded(function(args)
                local open = state.open_thread
                if open and open.buf == buf then
                    if
                        args.event == "InsertLeave"
                        and open.comment == nil
                        and #open.thread.comments > 0
                        and open:text() == ""
                        and not state.drafts:is_sending(Drafts.key(open.thread))
                    then
                        open.button = "reply"
                        return open:focus("buttons")
                    end
                    open:changed(args.event ~= "TextChangedI")
                end
            end),
        })
        -- Entering insert at the end of a full row moves the cursor to a row of its own, without a change.
        vim.api.nvim_create_autocmd("InsertEnter", {
            group = augroup,
            buf = buf,
            callback = state.guarded(function()
                vim.schedule(state.guarded(function()
                    local open = state.open_thread
                    if open and open.buf == buf then
                        open:changed(false)
                    end
                end))
            end),
        })
    end
    self:mark_placeholder()
end

-- Puts back what :set changed in the thread's window, as it sets the current window too.
function Session.option_set()
    local open, option = state.open_thread, vim.fn.expand("<amatch>")
    if
        open
        and vim.api.nvim_get_current_win() == open.winid
        and open.window_options[option] ~= nil
    then
        vim.wo[open.winid][0][option] = open.window_options[option]
    end
end

-- Moves a buffer opened in its window, like with Ctrl-o or gf, to the code's window, at the cursor it opened at.
function Session.guard()
    local open, bufnr = state.open_thread, vim.api.nvim_get_current_buf()
    if not open or vim.api.nvim_get_current_win() ~= open.winid or bufnr == open.buf then
        return
    end
    local cursor = vim.api.nvim_win_get_cursor(open.winid)
    open:close()
    vim.api.nvim_win_set_buf(open.parent, bufnr)
    vim.api.nvim_win_set_cursor(open.parent, cursor)
    go_to_line(open.parent, cursor[1])
end

-- Drawing

-- Draws the thread again for the window's rows, which change with its width, and places the window.
function Session:redraw()
    for _ = 1, 2 do
        local rows = self:rows()
        self.drawn_rows = rows
        self.dirty = self.comment ~= "buttons"
            and state.drafts:draft(self.thread, self.comment) ~= nil
        marks.mark_line(self.bufnr, self.line)
        if state.open_thread ~= self or self:rows() == rows then
            return
        end
    end
end

-- Draws the thread again for the text, while typing only once its rows changed or it turned dirty or back, as
-- typing changes no other section's status.
function Session:changed(always)
    self:mark_placeholder()
    local dirty = self.comment ~= "buttons" and state.drafts:draft(self.thread, self.comment) ~= nil
    if always or self:rows() ~= self.drawn_rows then
        self:redraw()
    elseif dirty ~= self.dirty then
        self.dirty = dirty
        marks.mark_line(self.bufnr, self.line, true)
    end
end

-- Shows the window's text from the row, the cursor kept on what shows, as the window is only as high as shows.
-- The byte the line's wrapped row, from 0, starts at in the window.
function Session:row_start(lnum, row)
    local line = vim.api.nvim_buf_get_lines(self.buf, lnum - 1, lnum, false)[1]
    for _, col in ipairs(vim.str_utf_pos(line)) do
        local vcol = vim.fn.virtcol({ lnum, col }, false, self.winid)
        local range = { start_row = lnum - 1, end_row = lnum - 1, end_vcol = vcol }
        if vim.api.nvim_win_text_height(self.winid, range).all > row then
            return col - 1
        end
    end
    return #line
end

-- The selected icon on the first row when it is this section, as the layout draws it under the window.
function Session:mark_selected()
    local active = self:active()
    self.selected = active.selected == active.section
end

-- The window's column: the rail, then the selected icon on the first row of the text i goes to, then a space.
function Session.column()
    local open, options = state.open_thread, require("review.config").options.forge
    local resolved = open and open.thread.resolved
    local icon = open
        and open.selected
        and vim.v.lnum == 1
        and vim.v.virtnum == 0
        and "%#ReviewThreadEditable#" .. layout.cell(options.selected_icon)
    return ("%%#%s#%s%s%%#%s# "):format(
        resolved and "ReviewThreadResolvedRail" or "ReviewThreadRail",
        options.rail.left,
        icon or " ",
        resolved and "ReviewThreadResolved" or "ReviewThreadText"
    )
end

function Session:show_from(skipped, height)
    local winid, count = self.winid, vim.api.nvim_buf_line_count(self.buf)
    local function rows_of(lnum)
        return vim.api.nvim_win_text_height(winid, { start_row = lnum - 1, end_row = lnum - 1 }).all
    end
    local topline, above = 1, 0
    while topline < count and above + rows_of(topline) <= skipped do
        above, topline = above + rows_of(topline), topline + 1
    end
    local width = vim.api.nvim_win_get_width(winid) - gutter
    local bottom, shown = topline, above + rows_of(topline) - skipped
    while bottom < count and shown + rows_of(bottom + 1) <= height do
        bottom, shown = bottom + 1, shown + rows_of(bottom + 1)
    end
    local cursor = vim.api.nvim_win_get_cursor(winid)
    local row = math.min(math.max(cursor[1], topline), bottom)
    if row ~= cursor[1] then
        cursor = { row, 0 }
        vim.api.nvim_win_set_cursor(winid, cursor)
    end
    -- Off the rows scrolled off the top, as Neovim drops skipcol to show the cursor.
    if row == topline and skipped > above then
        local first = self:row_start(topline, skipped - above)
        if cursor[2] < first then
            vim.api.nvim_win_set_cursor(winid, { row, first })
        end
    end
    vim.api.nvim_win_call(winid, function()
        vim.fn.winrestview({ topline = topline, skipcol = (skipped - above) * width })
    end)
    self:place_rail(skipped > above)
end

-- The rail over smoothscroll's <<<, which hides the rest of it, while the top row is scrolled into.
function Session:place_rail(shown)
    if not shown then
        return self.rail:hide()
    end
    self.rail:show(
        require("review.config").options.forge.rail.left,
        { relative = "win", win = self.winid, row = 0, col = 0 },
        self.thread.resolved and "ReviewThreadResolvedRailCell" or "ReviewThreadRailCell"
    )
end

-- Over the section's text, only its rows in the code's window. Hidden while its line is off screen. Closes once
-- its thread or window is gone, and makes its buffer again once its comment changed, like after a delete.
function Session:place()
    -- Drawn first to know where the window goes.
    if not self.winid then
        return
    end
    if not (vim.api.nvim_win_is_valid(self.winid) and vim.api.nvim_win_is_valid(self.parent)) then
        return self:close()
    end
    local text, rail = self:text_rect()
    if not text then
        return self:close()
    end
    -- As last loaded, like after an edit was saved.
    local prev_resolved = self.thread.resolved
    self.thread = rail.thread
    if type(self.comment) == "number" and not self.thread.comments[self.comment] then
        self.comment = first_section(self.thread) and #self.thread.comments
    end
    local buf, button_row
    if self.comment == "buttons" then
        buf, button_row = self:draw_buttons()
    else
        buf = self:section_buffer()
    end
    if buf ~= self.buf then
        self:mount(buf)
        return self:redraw()
    elseif prev_resolved ~= self.thread.resolved then
        self:mount(buf)
    end
    if button_row and self.button and button_row.ranges[self.button] then
        vim.api.nvim_win_set_cursor(self.winid, { 1, button_row.ranges[self.button].byte })
    end
    self:mark_selected()
    local first = screen.row(self.parent, self.line, text.row)
    local top, bottom = screen.text_rows(self.parent)
    local skipped = first and math.max(top - first, 0) or 0
    local shown = first and math.min(text.rows, bottom - first + 1) - skipped or 0
    self.off_screen = shown < 1
    local hidden = self.off_screen or self.comment == "buttons"
    vim.api.nvim_win_set_config(self.winid, {
        relative = "editor",
        row = shown > 0 and first + skipped or 0,
        col = vim.fn.win_screenpos(self.parent)[2] - 1 + text.col - gutter,
        width = math.max(text.width, 1) + gutter,
        height = math.max(shown, 1),
        hide = hidden,
    })
    if not hidden then
        self:show_from(skipped, shown)
    else
        self:place_rail(false)
    end
end

function Session:close()
    if state.open_thread == self then
        state.open_thread = nil
    end
    if self.leave_autocmd then
        pcall(vim.api.nvim_del_autocmd, self.leave_autocmd)
    end
    self.rail:close()
    if self.winid and vim.api.nvim_win_is_valid(self.winid) then
        if vim.api.nvim_get_current_win() == self.winid then
            vim.cmd.stopinsert()
        end
        vim.api.nvim_win_close(self.winid, true)
    end
    if self.buttons_buf and vim.api.nvim_buf_is_valid(self.buttons_buf) then
        vim.api.nvim_buf_delete(self.buttons_buf, { force = true })
    end
    if vim.api.nvim_buf_is_loaded(self.bufnr) then
        marks.mark_line(self.bufnr, self.line)
    end
    Session.forget_unused()
end

-- Scrolling the code

-- The rows of the window's text above the line.
function Session:rows_above(lnum)
    if self.comment == "buttons" then
        return lnum > 1 and 1 or 0
    end
    return lnum > 1
            and vim.api.nvim_win_text_height(self.winid, { start_row = 0, end_row = lnum - 2 }).all
        or 0
end

-- The screen row of the cursor's line, past the window when scrolled off it.
function Session:cursor_screen_row()
    local text = self:text_rect()
    local offset = self:rows_above(vim.api.nvim_win_get_cursor(self.winid)[1])
    return text and screen.row(self.parent, self.line, text.row + offset), offset
end

-- Scrolls the code to put the row of the section's text, from 0, at the window's row, from 0.
function Session:scroll_row_to(offset, window_row)
    local text = assert(self:text_rect())
    screen.scroll_to(self.parent, self.line, text.row + offset, window_row)
end

-- Scrolls the code to show its cursor's line, all its wrapped rows that fit, like the cursor moving past the
-- window's edge, as the window only shows whole lines.
function Session:keep_cursor_shown()
    local row, offset = self:cursor_screen_row()
    if row then
        local top, bottom = screen.text_rows(self.parent)
        local lnum = vim.api.nvim_win_get_cursor(self.winid)[1]
        local rows = self:rows_above(lnum + 1) - offset
        local last = math.min(rows, bottom - top + 1) - 1
        if row < top then
            self:scroll_row_to(offset, 0)
        elseif row + last > bottom then
            self:scroll_row_to(offset + last, bottom - top)
        end
    end
end

local scroll_steps = { ["<C-e>"] = -1, ["<C-y>"] = 1 }

-- Scrolls the code by the key, which it follows. With a count, for a line of the code. Scrolled off screen, the
-- cursor goes to the code.
function Session:scroll_key(key, count)
    count = count or (vim.v.count > 0 and vim.v.count or "")
    local row, offset = self:cursor_screen_row()
    local top = screen.text_rows(self.parent)
    if screen.places[key] and count == "" and row then
        self:scroll_row_to(offset, screen.place_row(self.parent, screen.places[key]))
    elseif scroll_steps[key] and row then
        -- The cursor then kept in the window, like in code.
        self:scroll_row_to(offset, row - top + scroll_steps[key] * (count == "" and 1 or count))
    else
        vim.api.nvim_win_call(self.parent, function()
            vim.cmd("normal! " .. count .. vim.keycode(key))
        end)
    end
    self:place()
    if state.open_thread == self and self.off_screen then
        self:close()
        go_to_line(self.parent, vim.api.nvim_win_get_cursor(self.parent)[1])
    end
end

-- The section's line on the row of its text, from 0.
function Session:line_at(offset)
    local count = vim.api.nvim_buf_line_count(self.buf)
    for lnum = 1, count do
        if self:rows_above(lnum + 1) > offset then
            return lnum
        end
    end
    return count
end

-- Puts the cursor on what is on the code window's row, from 0: a line, or the section of a thread there, else the
-- one under it.
function Session.go_to_row(winid, row)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    local line, mark_row = screen.at_row(winid, row)
    if mark_row then
        for _, rail in ipairs(marks.rails_on(bufnr, line)) do
            if mark_row < rail.first_row + rail.rows then
                local sections = {}
                for i = 1, #rail.texts do
                    table.insert(sections, { comment = i, text = rail.texts[i] })
                end
                if rail.prompt then
                    table.insert(sections, { comment = nil, text = rail.prompt })
                end
                if rail.buttons then
                    table.insert(sections, { comment = "buttons", text = rail.buttons })
                end
                for i, section in ipairs(sections) do
                    if i == #sections or mark_row < section.text.row + section.text.rows then
                        local offset = math.min(
                            math.max(mark_row - section.text.row, 0),
                            section.text.rows - 1
                        )
                        return Session.open(
                            winid,
                            bufnr,
                            line,
                            rail.thread,
                            section.comment,
                            false,
                            offset
                        )
                    end
                end
            end
        end
        -- Past the threads, like on the deleted lines above the next.
        line = line + 1
    end
    if state.open_thread then
        state.open_thread:close()
    end
    go_to_line(winid, line)
end

-- Scrolls the code half a window of screen rows down or up, threads' rows too, the cursor keeping its row like
-- Ctrl-d, in a thread when one is there. A count sets 'scroll', like for Ctrl-d.
function Session.half_page(down)
    local open = state.open_thread
    local winid = open and open.parent or vim.api.nvim_get_current_win()
    if vim.v.count > 0 then
        vim.wo[winid].scroll = vim.v.count
    end
    local rows, top, bottom = vim.wo[winid].scroll, screen.text_rows(winid)
    local cursor_row = open and open:cursor_screen_row()
        or screen.line_row(winid, vim.api.nvim_win_get_cursor(winid)[1])
    local before = screen.top_row(winid)
    vim.api.nvim_win_call(winid, function()
        vim.cmd("normal! " .. rows .. vim.keycode(down and "<C-e>" or "<C-y>"))
    end)
    -- Moving the rest at either end, like Ctrl-d.
    local left = rows - math.abs(screen.top_row(winid) - before)
    local row = (cursor_row or top) - top + (down and left or -left)
    Session.go_to_row(winid, math.min(math.max(row, 0), bottom - top))
end

-- Scrolls the code a screen row down or up, or the count, like Ctrl-e and Ctrl-y. A line scrolled out of the window
-- pushes the cursor onto what is at its edge then, a thread's text when there.
function Session.scroll_code(down)
    local winid, count = vim.api.nvim_get_current_win(), vim.v.count1
    local line = vim.fn.line(".")
    vim.cmd("normal! " .. count .. vim.keycode(down and "<C-e>" or "<C-y>"))
    if vim.fn.line(".") == line then
        return
    end
    local top, bottom = screen.text_rows(winid)
    local scrolloff = vim.wo[winid].scrolloff
    scrolloff =
        math.min(scrolloff < 0 and vim.go.scrolloff or scrolloff, math.floor((bottom - top) / 2))
    Session.go_to_row(winid, down and scrolloff or bottom - top - scrolloff)
end

-- Moving

-- Puts the window on the section, the cursor on its first line or last.
function Session:focus(comment, at_end)
    self.comment = comment
    if comment == "buttons" then
        self:ensure_button()
    end
    local buf = self:section_buffer()
    self:mount(buf)
    vim.api.nvim_set_current_win(self.winid)
    self:show_cursor_at(at_end and vim.api.nvim_buf_line_count(buf) or 1)
end

function Session:step_button(delta)
    local next_id = Button.step(self:buttons(), self.button, delta)
    if next_id and next_id ~= self.button then
        self.button = next_id
        local _, row = self:draw_buttons()
        local range = row.ranges[self.button]
        if range then
            vim.api.nvim_win_set_cursor(self.winid, { 1, range.byte })
        end
        marks.mark_line(self.bufnr, self.line)
    end
end

function Session:press_button()
    if self.button == "reply" then
        self:focus(nil, true)
        if state.open_thread == self then
            vim.cmd.startinsert({ bang = true })
        end
    elseif self.button == "resolve" then
        Session.resolve(self.bufnr, self.line, self.thread)
    end
end

-- Puts the cursor on the line, the code scrolled to show it before and after drawing, as placing keeps the cursor
-- on what shows.
function Session:show_cursor_at(lnum)
    vim.api.nvim_win_set_cursor(self.winid, { lnum, 0 })
    self:keep_cursor_shown()
    self:redraw()
    if state.open_thread == self then
        self:keep_cursor_shown()
        self:place()
    end
end

-- Leaves down or up, for the thread next to it under the same line, or the lines around it.
function Session:step_out(down)
    local threads = marks.threads_on(self.bufnr, self.line)
    for i, thread in ipairs(threads) do
        local next_thread = threads[i + (down and 1 or -1)]
        if thread.id == self.thread.id and next_thread then
            local comment = down and first_section(next_thread) or last_section(next_thread)
            return Session.open(self.parent, self.bufnr, self.line, next_thread, comment, not down)
        end
    end
    self:close()
    go_to_line(self.parent, down and self.line + 1 or self.line)
end

-- Moves down or up through its lines, past them into the next section, thread or line.
function Session:move(down)
    local line, count = vim.fn.line("."), vim.v.count1
    if (down and line + count <= vim.fn.line("$")) or (not down and line - count >= 1) then
        vim.cmd("normal! " .. count .. (down and "j" or "k"))
        self:keep_cursor_shown()
        return self:place()
    end
    local found, comment = self:neighbour(down, self.comment)
    if not found then
        return self:step_out(down)
    end
    self:focus(comment, not down)
end

-- Writes in the editable section nearest, by the key. A, I, o and O act as on its line. i and a type at its start
-- when it is below, else at its end.
function Session:write(key)
    local comment = self:nearest_editable()
    local below = comment == nil or (type(self.comment) == "number" and comment > self.comment)
    self:focus(comment, not below)
    local exact = vim.list_contains({ "o", "O", "A", "I" }, key)
    vim.api.nvim_feedkeys(exact and key or below and "i" or "A", "ni", false)
end

-- Sending

-- A new thread in place of the thread being deleted, with its reply, which the session on it goes to.
local function restart(thread)
    local new =
        vim.tbl_extend("force", thread, { id = "new:" .. thread.id, comments = {}, new = true })
    state.drafts:move(thread, new)
    table.insert(state.new_threads, new)
    if state.open_thread and state.open_thread.thread.id == thread.id then
        state.open_thread.thread = new
    end
    return new
end

-- Sends the thread's comment of the index as its edit, deleting it when emptied, or its reply. Spins while sending.
-- Without a change worth sending, it goes back to what it was.
function Session.send(bufnr, line, thread, comment)
    local function redraw()
        if vim.api.nvim_buf_is_loaded(bufnr) then
            marks.mark_line(bufnr, line)
        end
    end
    local posting, key = state.generation, Drafts.key(thread, comment)
    -- Already sending, as Enter again would send it twice.
    if state.drafts:is_sending(key) then
        return redraw()
    end
    if not state.drafts:has_sendable_change(thread, comment) then
        state.drafts:revert(thread, comment)
        return redraw()
    end
    local text = state.drafts:text(thread, comment)
    local body = vim.trim(text)
    -- The thread is gone once its comments are deleted, so a reply starts it again.
    if not comment and state.drafts:deleting_all(thread) then
        thread = restart(thread)
        key = Drafts.key(thread)
        marks.mark(bufnr)
    end
    local deleting = comment and body == ""
    state.drafts:send_started(key)
    marks.spin()
    redraw()
    -- The threads loaded have it now.
    local function sent(result)
        state.drafts:send_done(key)
        -- Loaded as the started thread instead, which the session on it goes to.
        if thread.new then
            state.new_threads = vim.tbl_filter(function(other)
                return other.id ~= thread.id
            end, state.new_threads)
            if state.open_thread and state.open_thread.thread.id == thread.id then
                state.open_thread.thread = result
            end
        end
        if deleting then
            state.drafts:deleted(thread, comment)
        elseif comment then
            state.drafts:saved(thread, comment, text)
        else
            -- Posted, so no longer undone into a draft.
            state.drafts:drop(thread)
        end
    end
    local function posted(result, reason)
        if posting ~= state.generation then
            return
        end
        if reason then
            state.drafts:send_done(key)
            redraw()
            return state.warn(reason)
        end
        -- Sending until loaded with it, so it spins until shown, not twice where a load under way has it.
        require("review.forge").load(function()
            sent(result)
        end, function(threads)
            for _, loaded in ipairs(threads) do
                if thread.new and type(result) == "table" and loaded.id == result.id then
                    return true
                elseif not thread.new and loaded.id == thread.id then
                    return not comment and #loaded.comments > #thread.comments
                end
            end
        end)
    end
    local integration = assert(state.integration)
    if thread.new then
        integration:start(require("review.session").branch, thread, body, state.guarded(posted))
    elseif deleting then
        integration:delete(thread, comment, state.guarded(posted))
    elseif comment then
        integration:edit(thread, comment, body, state.guarded(posted))
    else
        integration:reply(thread, body, state.guarded(posted))
    end
end

function Session.resolve(bufnr, line, thread)
    if thread.new or thread.draft then
        return
    end
    local function redraw()
        if vim.api.nvim_buf_is_loaded(bufnr) then
            marks.mark_line(bufnr, line)
        end
    end
    local posting, key = state.generation, Drafts.key(thread, "resolve")
    if state.drafts:is_sending(key) then
        return
    end
    local target = not thread.resolved
    local label = vim.fn.fnamemodify(thread.path, ":t") .. ":" .. line
    local progress = state.progress(
        (target and "Resolving " or "Unresolving ") .. label,
        "review.resolve." .. tostring(thread.id)
    )
    state.drafts:send_started(key)
    marks.spin()
    redraw()
    local integration = assert(state.integration)
    local ok, err = pcall(
        integration.resolve,
        integration,
        thread,
        target,
        state.guarded(function(result, reason)
            if posting ~= state.generation then
                return
            end
            if reason or not result then
                state.drafts:send_done(key)
                redraw()
                return progress:done(reason or "Could not update thread", vim.log.levels.WARN)
            end
            require("review.forge").load(function()
                state.drafts:send_done(key)
                progress:done((target and "Resolved " or "Unresolved ") .. label)
            end, function(threads)
                for _, loaded in ipairs(threads) do
                    if loaded.id == thread.id then
                        return loaded.resolved == target
                    end
                end
            end)
        end)
    )
    if not ok then
        state.drafts:send_done(key)
        progress:done()
        error(err, 0)
    end
end

-- Keys

local function with_session(fn)
    return state.guarded(function()
        local open = state.open_thread
        if open and open.buf == vim.api.nvim_get_current_buf() then
            fn(open)
        end
    end)
end

local handlers = {
    j = function(open)
        open:move(true)
    end,
    k = function(open)
        open:move(false)
    end,
    q = function(open)
        open:close()
        go_to_line(open.parent, open.line)
    end,
    ["<CR>"] = function(open)
        if open.comment == "buttons" then
            open:press_button()
        elseif open:editable(open.comment) then
            Session.send(open.bufnr, open.line, open.thread, open.comment)
        end
    end,
    -- Over the thread too, as the window's text would scroll instead.
    ["<ScrollWheelDown>"] = function(open)
        open:scroll_key("<C-e>", tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3)
    end,
    ["<ScrollWheelUp>"] = function(open)
        open:scroll_key("<C-y>", tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3)
    end,
}
handlers["<Down>"], handlers["<Up>"] = handlers.j, handlers.k
for _, key in ipairs({ "zz", "zt", "zb", "z<CR>", "z.", "z-", "<C-e>", "<C-y>" }) do
    handlers[key] = function(open)
        open:scroll_key(key)
    end
end
for key, down in pairs(screen.half_pages) do
    handlers[key] = function()
        Session.half_page(down)
    end
end
-- Leaves the thread for its line in the code's window, for what follows to act on that window.
local function leave_for_code(open)
    open:close()
    go_to_line(open.parent, open.line)
end

-- These move the cursor through the code, or from its window, as from the float wincmd moves to the code under it, or
-- change its windows, which the thread's float would split or resize instead.
local window_keys = { "<C-f>", "<C-b>", "gg", "G" }
local after_wincmd = "h j k l s S v n o c q x r R K J H L T ^ + - < > = _ | "
    .. "<C-s> <C-v> <C-n> <C-o> <C-x> <C-r>"
for _, key in ipairs(vim.split(after_wincmd, " ")) do
    table.insert(window_keys, "<C-w>" .. key)
end
for _, key in ipairs(window_keys) do
    handlers[key] = function(open)
        local count = vim.v.count > 0 and vim.v.count or ""
        leave_for_code(open)
        vim.cmd("normal! " .. count .. vim.keycode(key))
    end
end
-- Commands that change windows, which then change the code's, as the thread is left before they run.
local window_commands =
    vim.split("split vsplit new vnew sview sbuffer sfind only close resize wincmd", " ")

-- On leaving the command line, from the thread's window.
function Session.cmdline_leave()
    local open = state.open_thread
    if
        not open
        or vim.v.event.abort
        or vim.fn.getcmdtype() ~= ":"
        or vim.api.nvim_get_current_win() ~= open.winid
    then
        return
    end
    local ok, parsed = pcall(vim.api.nvim_parse_cmd, vim.fn.getcmdline(), {})
    if ok and vim.list_contains(window_commands, parsed.cmd) then
        leave_for_code(open)
    end
end
local write_keys = { "i", "a", "I", "A", "o", "O" }

-- Maps the keys in the section's buffer, and on a comment of someone else's, the keys that write in ours.
function Session.map(buf, read_only, is_buttons)
    for key, handler in pairs(handlers) do
        vim.keymap.set("n", key, with_session(handler), { buffer = buf, nowait = true })
    end
    if read_only then
        for _, key in ipairs(write_keys) do
            vim.keymap.set(
                "n",
                key,
                with_session(function(open)
                    open:write(key)
                end),
                { buffer = buf, nowait = true }
            )
        end
    end
    if is_buttons then
        for _, key in ipairs({ "h", "<Left>", "<S-Tab>" }) do
            vim.keymap.set(
                "n",
                key,
                with_session(function(open)
                    open:step_button(-1)
                end),
                { buffer = buf, nowait = true }
            )
        end
        for _, key in ipairs({ "l", "<Right>", "<Tab>" }) do
            vim.keymap.set(
                "n",
                key,
                with_session(function(open)
                    open:step_button(1)
                end),
                { buffer = buf, nowait = true }
            )
        end
        for _, key in ipairs({ "p", "P" }) do
            vim.keymap.set(
                "n",
                key,
                with_session(function(open)
                    open:focus(nil, true)
                    vim.api.nvim_feedkeys(key, "ni", false)
                end),
                { buffer = buf, nowait = true }
            )
        end
    end
end

-- Opening

-- Opens it on the thread under the line of the window, on the comment of the index or the reply, the cursor on its
-- first line or last, or on the row of its text, from 0.
function Session.open(parent, bufnr, line, thread, comment, at_end, offset)
    if state.open_thread then
        state.open_thread:close()
    end
    local self = setmetatable({
        parent = parent,
        bufnr = bufnr,
        line = line,
        thread = thread,
        comment = comment,
        rail = require("shared.cell").new({ zindex = 36 }),
    }, Session)
    if comment == "buttons" then
        self:ensure_button()
    end
    state.open_thread = self
    marks.mark_line(bufnr, line)
    local text, rail = self:text_rect()
    if not text then
        state.open_thread = nil
        return
    end
    self.thread = rail.thread
    local buf = self:section_buffer()
    self.winid = vim.api.nvim_open_win(buf, true, {
        relative = "editor",
        row = 0,
        col = 0,
        width = math.max(text.width, 1) + gutter,
        height = 1,
        style = "minimal",
        -- Over the rail, rather than in 'winborder'.
        border = "none",
        zindex = 35,
        hide = comment == "buttons",
    })
    self:mount(buf)
    -- The code's cursor on the thread's line, for its cursorline, unless scrolled off, as the code would scroll back
    -- to it.
    if vim.fn.screenpos(parent, line, 1).row ~= 0 then
        vim.api.nvim_win_set_cursor(parent, { line, vim.api.nvim_win_get_cursor(parent)[2] })
    end
    state.cursors[parent] = state.cursor_at(parent, line)
    local lnum = offset and self:line_at(offset) or at_end and vim.api.nvim_buf_line_count(buf) or 1
    self:show_cursor_at(lnum)
    if state.open_thread ~= self then
        return
    end
    -- Leaving it another way, like with the mouse, closes it.
    self.leave_autocmd = vim.api.nvim_create_autocmd("WinLeave", {
        group = augroup,
        callback = function()
            if vim.api.nvim_get_current_win() == self.winid then
                vim.schedule(state.guarded(function()
                    if
                        state.open_thread == self
                        and vim.api.nvim_get_current_win() ~= self.winid
                    then
                        self:close()
                    end
                end))
            end
        end,
    })
end

-- Steps into the thread the cursor moved past by a line, from its line or the line below it.
function Session.step_in()
    local winid, bufnr, line =
        vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local before = state.cursors[winid]
    state.cursors[winid] = state.cursor_at(winid, line)
    if
        not before
        or before.bufnr ~= bufnr
        or before.tick ~= vim.b[bufnr].changedtick
        or vim.api.nvim_get_mode().mode ~= "n"
    then
        return
    end
    -- Down into the first thread under the line before, or up into the last under this one, at its reply.
    local down = line == before.line + 1
    if down or line == before.line - 1 then
        local threads = marks.threads_on(bufnr, down and before.line or line)
        local thread = down and threads[1] or threads[#threads]
        if thread then
            -- As before the move, which scrolled to the line past the thread, so only the thread scrolls in.
            vim.fn.winrestview(before.view)
            local comment = down and first_section(thread) or last_section(thread)
            Session.open(winid, bufnr, down and before.line or line, thread, comment, not down)
        end
    end
end

-- Moves down like j, stepping into the thread under the last line itself, as there j moves no cursor.
function Session.down()
    local winid, bufnr, line =
        vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.fn.line(".")
    local thread = vim.v.count1 == 1
        and line == vim.fn.line("$")
        and marks.threads_on(bufnr, line)[1]
    if thread then
        return Session.open(winid, bufnr, line, thread, first_section(thread))
    end
    vim.cmd("normal! " .. vim.v.count1 .. "j")
end

-- Steps into the thread in the window, at its first section or its end, else goes to the line, like when threads
-- are hidden.
function Session.step_to(winid, thread, line, at_end)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    for _, found in ipairs(marks.threads_in(bufnr)) do
        if found.thread.id == thread.id then
            -- The code scrolled to the thread's line first, for the thread to show.
            go_to_line(winid, found.line)
            local comment = at_end and last_section(found.thread) or first_section(found.thread)
            return Session.open(winid, bufnr, found.line, found.thread, comment)
        end
    end
    go_to_line(winid, line)
end

-- Steps to the next or previous thread start, or with to_end end, like ]m and ]M. Starts and ends are in the order
-- they show, a thread's start at 2i and end at 2i + 1, the cursor between them. Threads under a line are after it.
function Session.jump(forward, to_end)
    local open = state.open_thread
    local winid = open and open.parent or vim.api.nvim_get_current_win()
    local bufnr, cursor_line = vim.api.nvim_win_get_buf(winid), vim.fn.line(".", winid)
    local threads = marks.threads_in(bufnr)
    -- Where the cursor is, from first to last, as a thread without comments starts and ends on its reply.
    local first, last = 2 * #threads + 1.5, 2 * #threads + 1.5
    for i, found in ipairs(threads) do
        if open and found.thread.id == open.thread.id then
            local start = open.comment == first_section(found.thread)
            local at_end = open.comment == last_section(found.thread)
            first = 2 * i + (start and 0 or at_end and 1 or 0.5)
            last = at_end and 2 * i + 1 or first
            break
        elseif not open and found.line >= cursor_line then
            first, last = 2 * i - 0.5, 2 * i - 0.5
            break
        end
    end
    -- The thread the cursor is in or after, by its start or end when that is on the way, else the next or previous.
    local own = math.floor((forward and last or first) / 2)
    local point = 2 * own + (to_end and 1 or 0)
    local on_the_way = forward and point > last or not forward and point < first
    local target = threads[on_the_way and own or own + (forward and 1 or -1)]
    if not target then
        return
    end
    if open and target.thread.id == open.thread.id then
        local comment = to_end and last_section(open.thread) or first_section(open.thread)
        return open:focus(comment, false)
    end
    if open then
        open:close()
    end
    Session.step_to(winid, target.thread, target.line, to_end)
end

return Session
