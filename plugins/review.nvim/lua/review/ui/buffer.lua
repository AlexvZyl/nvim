-- Buffer is an open buffer of a reviewed file: its Files at the base and HEAD, its Diffs against them, and their drawing.
local config = require("review.config")
local scroll = require("review.ui.scroll")
local Text = require("review.data.text")
local Diff = require("review.data.diff")
local syntax = require("review.ui.syntax")

---@class Buffer
---@field bufnr integer
---@field base File? At the merge base, or the reviewed version in the since_review view
---@field head File?
---@field committed Diff Base to HEAD
---@field committed_positions table<integer, number> Where its deleted lines sit between HEAD's lines
---@field unchanged Diff HEAD to itself, for when the buffer is as in HEAD
---@field files_changed boolean Set when new Files arrive, so the next update renders
---@field from_base Diff Base to the buffer
---@field from_head Diff HEAD to the buffer, the uncommitted changes
---@field current Text The buffer's text, as last diffed
---@field changed_lines table<integer, string> Highlight group by changed line
---@field syntax_states table<Text, table> Syntax state of each Text deleted lines come from
---@field deleted_marks table<integer, table> Content of each deleted-lines mark by id
---@field style_key string? The style deleted lines were drawn with
---@field gutter_width integer? Width of the number and sign columns
---@field number_padding integer? Cells after the line number
---@field gutter_measured boolean? Whether a window showing the buffer measured the gutter
---@field gutter_layout { lead: integer, statuscolumn: boolean }? Cells before the sign, and if a statuscolumn draws it
---@field rendered_lines string[]? What was last rendered
---@field rendered_diff Diff?
---@field rendered_tick integer?
local Buffer = {}
Buffer.__index = Buffer

local deleted_namespace = vim.api.nvim_create_namespace("review_deleted")

-- Drawing

Buffer.namespace = vim.api.nvim_create_namespace("review")

-- By group name. Marks take ids faster than names.
local hl_ids = setmetatable({}, {
    __index = function(ids, name)
        ids[name] = vim.api.nvim_get_hl_id_by_name(name)
        return ids[name]
    end,
})

-- A space when empty, as a sign needs a cell.
local function sign_text(uncommitted)
    local text = config.options.signs[uncommitted and "uncommitted" or "committed"]
    return text ~= "" and text or " "
end

-- Whether a statuscolumn draws the signs through statuscolumn(), so marks leave them blank, in the line number's
-- background for the sign column.
Buffer.in_statuscolumn = false

-- Kind is Add or Delete.
function Buffer.sign(bufnr, first_line, last_line, uncommitted, kind)
    local group = "Review" .. (uncommitted and "Local" or "") .. kind
    vim.api.nvim_buf_set_extmark(bufnr, Buffer.namespace, first_line - 1, 0, {
        end_row = last_line - 1,
        line_hl_group = group,
        number_hl_group = group .. "Nr",
        sign_text = Buffer.in_statuscolumn and "  " or sign_text(uncommitted),
        sign_hl_group = Buffer.in_statuscolumn and group .. "Nr" or "ReviewSign" .. group:sub(7),
        priority = config.options.sign_priority,
    })
end

-- Sets the marks again with blank signs.
local function blank_signs()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        for _, mark in
            ipairs(
                vim.api.nvim_buf_get_extmarks(bufnr, Buffer.namespace, 0, -1, { details = true })
            )
        do
            local details = mark[4]
            vim.api.nvim_buf_set_extmark(bufnr, Buffer.namespace, mark[2], 0, {
                id = mark[1],
                end_row = details.end_row,
                line_hl_group = details.line_hl_group,
                number_hl_group = details.number_hl_group,
                priority = details.priority,
                sign_text = "  ",
                sign_hl_group = details.number_hl_group,
            })
        end
    end
end

-- By line group, as drawn on each row. Cleared with the review, as the signs can change.
local statuscolumn_signs = {}
-- Reused on every row.
local row_start, statuscolumn_opts = { 0, 0 }, { details = true, overlap = true, limit = 1 }

function Buffer.stop_statuscolumn()
    Buffer.in_statuscolumn, statuscolumn_signs = false, {}
end

-- The sign of the line drawn, also on wrapped rows, which the sign column leaves empty.
function Buffer.statuscolumn()
    if not Buffer.in_statuscolumn then
        Buffer.in_statuscolumn = true
        -- Not while drawing.
        vim.schedule(blank_signs)
    end
    if vim.v.virtnum < 0 then
        return "  "
    end
    row_start[1] = vim.v.lnum - 1
    local mark = vim.api.nvim_buf_get_extmarks(
        0,
        Buffer.namespace,
        row_start,
        row_start,
        statuscolumn_opts
    )[1]
    if not mark then
        return "  "
    end
    local group = mark[4].line_hl_group
    local sign = statuscolumn_signs[group]
    if not sign then
        local text = sign_text(group:find("Local") ~= nil)
        sign = "%#ReviewSign"
            .. group:sub(7)
            .. "#"
            .. text
            .. string.rep(" ", 2 - vim.fn.strdisplaywidth(text))
            .. "%*"
        statuscolumn_signs[group] = sign
    end
    return sign
end

-- The number and sign columns as chunks, for virtual lines: the sign over the sign column's background, or the line
-- number's under a statuscolumn. number_text goes where the number does when it fits, on the line's background.
local function gutter_chunks(gutter_width, number_padding, layout, uncommitted, kind, number_text)
    local text, group = sign_text(uncommitted), "Review" .. (uncommitted and "Local" or "") .. kind
    -- Up to the sign column's two cells, which a window without one has no room for.
    local sign_cells = math.min(2, gutter_width - layout.lead)
    text = text .. string.rep(" ", math.max(sign_cells - vim.fn.strdisplaywidth(text), 0))
    local space = gutter_width - layout.lead - vim.fn.strdisplaywidth(text)
    local chunks = {
        { string.rep(" ", layout.lead), hl_ids.LineNr },
        {
            text,
            {
                hl_ids[layout.statuscolumn and group .. "Nr" or "SignColumn"],
                hl_ids["ReviewSign" .. group:sub(7)],
            },
        },
    }
    if not number_text then
        table.insert(chunks, { string.rep(" ", space), hl_ids[group .. "Nr"] })
        return chunks
    end
    local number = number_text .. string.rep(" ", number_padding)
    number = vim.fn.strdisplaywidth(number) > space and "" or number
    table.insert(chunks, {
        string.rep(" ", space - vim.fn.strdisplaywidth(number)) .. number,
        hl_ids[group .. "Number"],
    })
    return chunks
end

-- A deleted line as rows of chunks: highlighted by byte, scrolled by leftcol, wrapped every row_width cells when
-- given, and each padded to the window's edge.
local function deleted_text_chunks(text, highlights, uncommitted, leftcol, tabstop, row_width)
    local group = uncommitted and "ReviewLocalDelete" or "ReviewDelete"
    local line_id, background_id = hl_ids[group], hl_ids[group .. "Background"]
    local rows, chunks, width, last_group = {}, {}, 0, nil
    -- Cells before the row's first shown one.
    local row_start = leftcol
    -- Merges neighbours with the same highlight.
    local function add(part, part_group)
        if chunks[1] and part_group == last_group then
            chunks[#chunks][1] = chunks[#chunks][1] .. part
        else
            table.insert(
                chunks,
                { part, part_group and { line_id, hl_ids[part_group], background_id } or line_id }
            )
        end
        last_group = part_group
    end
    local function end_row()
        table.insert(
            chunks,
            { string.rep(" ", math.max(vim.o.columns - width + row_start, 0)), line_id }
        )
        table.insert(rows, chunks)
        chunks, last_group, row_start = {}, nil, width
    end
    -- Start of the current run of visible bytes. A byte loop, as the JIT does not compile gmatch.
    local run_start, byte = nil, 1
    while byte <= #text do
        local byte_group, code = highlights[byte], text:byte(byte)
        -- Skips UTF-8 continuation bytes.
        local next_char = byte + 1
        while (text:byte(next_char) or 0) >= 128 and text:byte(next_char) < 192 do
            next_char = next_char + 1
        end
        -- Control characters show as two, like ^A.
        local cells = code == 9 and tabstop - width % tabstop
            or (code < 32 or code == 127) and 2
            or code < 128 and 1
            or vim.api.nvim_strwidth(text:sub(byte, next_char - 1))
        -- Goes on the next row when it does not fit, like a wide character at the window's edge.
        if row_width and width + cells > row_start + row_width and width > row_start then
            if run_start then
                add(text:sub(run_start, byte - 1), highlights[run_start])
                run_start = nil
            end
            end_row()
        end
        width = width + cells
        local visible_cells = math.min(cells, width - leftcol)
        -- Tabs, and wide characters cut by the window edge (as <), are drawn as blanks.
        local blank = visible_cells > 0 and (code == 9 or visible_cells < cells)
        if run_start and (blank or byte_group ~= highlights[run_start]) then
            add(text:sub(run_start, byte - 1), highlights[run_start])
            run_start = nil
        end
        if blank then
            add(
                code == 9 and string.rep(" ", visible_cells)
                    or "<" .. string.rep(" ", visible_cells - 1),
                byte_group
            )
        elseif visible_cells > 0 then
            run_start = run_start or byte
        end
        byte = next_char
    end
    if run_start then
        add(text:sub(run_start), highlights[run_start])
    end
    end_row()
    return rows
end

-- Buffers

-- For files git does not have at a revision.
local EMPTY = Text.new("")

local function text_of(file)
    return file and file.text or EMPTY
end

-- By buffer number.
local attached = {}

function Buffer.get(bufnr)
    return attached[bufnr]
end

function Buffer.each()
    return pairs(attached)
end

function Buffer.new(bufnr)
    local self = setmetatable({
        bufnr = bufnr,
        files_changed = false,
        changed_lines = {},
        syntax_states = setmetatable({}, { __mode = "k" }),
        deleted_marks = {},
    }, Buffer)
    attached[bufnr] = self
    for keymap, forward in pairs({ next_hunk = true, prev_hunk = false }) do
        if config.options.keymaps[keymap] then
            vim.keymap.set("n", config.options.keymaps[keymap], function()
                self:jump_to_hunk(forward)
            end, { buffer = bufnr })
        end
    end
    return self
end

function Buffer:detach()
    attached[self.bufnr] = nil
    if vim.api.nvim_buf_is_valid(self.bufnr) then
        for _, ns in ipairs({ Buffer.namespace, deleted_namespace }) do
            vim.api.nvim_buf_clear_namespace(self.bufnr, ns, 0, -1)
        end
        for _, lhs in ipairs({ config.options.keymaps.next_hunk, config.options.keymaps.prev_hunk }) do
            pcall(vim.keymap.del, "n", lhs, { buffer = self.bufnr })
        end
    end
end

-- New Files from git. Unchanged texts keep their diffs and highlights.
function Buffer:set_files(base, head)
    local unchanged = self.base
        and text_of(self.base).data == text_of(base).data
        and text_of(self.head).data == text_of(head).data
    if not unchanged then
        self.base, self.head = base, head
        -- Indexed once loaded, as deleted lines are read from them.
        text_of(base):index_lines()
        text_of(head):index_lines()
        self.committed = Diff.new(text_of(base), text_of(head))
        self.committed_positions = self.committed:deleted_positions()
        self.unchanged = Diff.unchanged(text_of(head))
        self.files_changed = true
    end
    self:update()
end

-- Diffs the buffer's lines and renders them.
function Buffer:update()
    local bufnr = self.bufnr
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end
    -- Already rendered as it is, like when attached again after HEAD moved without changing the file.
    if not self.files_changed and self.rendered_tick == vim.b[bufnr].changedtick then
        return self:restyle()
    end
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local data = Text.written(bufnr, lines)
    local base_text, head_text = text_of(self.base), text_of(self.head)
    if data == head_text.data then
        self.current = head_text
        self.from_base, self.from_head = self.committed, self.unchanged
    else
        local previous, current = self.current, Text.new(data)
        local first, last, new_last = self:edited_lines(lines, current)
        local function diff(rendered, old)
            if first and rendered.old_text == old and rendered.new_text == previous then
                return rendered:edited(current, first, last, new_last)
            end
            return Diff.new(old, current)
        end
        self.current = current
        self.from_base = diff(self.from_base, base_text)
        -- Without commits to the file everything is uncommitted.
        local no_commits = head_text.data == base_text.data
        self.from_head = no_commits and self.from_base or diff(self.from_head, head_text)
    end
    self.files_changed = false
    -- Now, as TextChanged comes before the redraw.
    self:render()
    if self.rendered_lines then
        scroll.keep(bufnr, self.rendered_lines, lines)
    end
    self.rendered_lines, self.rendered_diff, self.rendered_tick =
        lines, self.from_base, vim.b[bufnr].changedtick
end

-- The lines changed since the render, as lines first to last of the rendered ones replaced by first to new_last.
-- Nil when the rest of the text changed too, like a byte order mark or a newline at the end.
function Buffer:edited_lines(lines, current)
    local rendered, previous = self.rendered_lines, self.current
    if not rendered or self.files_changed then
        return nil
    end
    local first, last, new_last = 1, #rendered, #lines
    while first <= last and first <= new_last and rendered[first] == lines[first] do
        first = first + 1
    end
    while last >= first and new_last >= first and rendered[last] == lines[new_last] do
        last, new_last = last - 1, new_last - 1
    end
    local same_start = previous:index_lines().line_starts[first]
        == current:index_lines().line_starts[first]
    local same_end = previous:line_count() - #rendered == current:line_count() - #lines
    if same_start and same_end then
        return first, last, new_last
    end
end

function Buffer:render()
    self:sign_added_lines()
    self:draw_deleted_lines()
    require("review.ui.diagnostics").apply(self.bufnr)
end

-- Draws the deleted lines again when how they are drawn changed, like after a scroll, a resize or a new filetype.
function Buffer:restyle()
    if self:deleted_style().key ~= self.style_key then
        self:draw_deleted_lines()
        require("review.ui.diagnostics").apply(self.bufnr)
    end
end

-- Redraws after a change without TextChanged, like an edit in another window.
function Buffer:refresh()
    if self.rendered_tick ~= vim.b[self.bufnr].changedtick then
        self:update()
    else
        self:restyle()
    end
end

-- Keeps marks already on the right lines.
function Buffer:sign_added_lines()
    local bufnr, existing = self.bufnr, {}
    for _, mark in
        ipairs(vim.api.nvim_buf_get_extmarks(bufnr, Buffer.namespace, 0, -1, { details = true }))
    do
        local mark_key = mark[2] .. " " .. mark[4].end_row .. " " .. mark[4].line_hl_group
        -- Edits can move marks onto the same lines.
        if existing[mark_key] then
            vim.api.nvim_buf_del_extmark(bufnr, Buffer.namespace, mark[1])
        else
            existing[mark_key] = mark[1]
        end
    end
    local changed_lines, run_start = {}, nil
    for line in self.from_base:each_added_line() do
        changed_lines[line] = "ReviewAdd"
    end
    for line in self.from_head:each_added_line() do
        changed_lines[line] = "ReviewLocalAdd"
    end
    for line = 1, vim.api.nvim_buf_line_count(bufnr) + 1 do
        if run_start and changed_lines[line] ~= changed_lines[run_start] then
            local mark_key = (run_start - 1) .. " " .. (line - 2) .. " " .. changed_lines[run_start]
            if existing[mark_key] then
                existing[mark_key] = nil
            else
                Buffer.sign(
                    bufnr,
                    run_start,
                    line - 1,
                    changed_lines[run_start] == "ReviewLocalAdd",
                    "Add"
                )
            end
            run_start = nil
        end
        run_start = run_start or changed_lines[line] and line
    end
    for _, id in pairs(existing) do
        vim.api.nvim_buf_del_extmark(bufnr, Buffer.namespace, id)
    end
    self.changed_lines = changed_lines
end

function Buffer:display_window()
    return vim.fn.win_findbuf(self.bufnr)[1] or vim.api.nvim_get_current_win()
end

function Buffer:gutter(uncommitted, kind, number_text)
    return gutter_chunks(
        self.gutter_width,
        self.number_padding,
        self.gutter_layout or { lead = 1, statuscolumn = true },
        uncommitted,
        kind,
        number_text
    )
end

-- Width of the window's number and sign columns. Until the window draws the buffer, a statuscolumn still has its
-- width for the buffer before, so it is measured at the last line number, like the window will. A window showing
-- another buffer cannot measure it, so its width is used until it is drawn. Also gives the cells after the number,
-- and whether the window shows the buffer, as otherwise they are a guess.
local function measure_gutter(winid, bufnr)
    local statuscolumn = vim.wo[winid].statuscolumn
    local shown = vim.api.nvim_win_get_buf(winid) == bufnr
    if statuscolumn ~= "" and shown then
        local last_line = vim.api.nvim_buf_line_count(bufnr)
        local drawn = vim.api.nvim_eval_statusline(
            statuscolumn,
            { winid = winid, use_statuscol_lnum = last_line }
        )
        return drawn.width, #drawn.str:match("%s*$"), true
    end
    return vim.fn.getwininfo(winid)[1].textoff, 1, shown
end

-- After a redraw: the window's width, and the cells after the number if they were a guess.
function Buffer:remeasure_gutter(gutter_width)
    self.gutter_width = gutter_width
    if not self.gutter_measured then
        local _
        _, self.number_padding, self.gutter_measured =
            measure_gutter(self:display_window(), self.bufnr)
    end
end

-- Multi-line injected languages, like markdown code blocks: { first_row, last_row, lang }, inner ones last.
local function injected_blocks(bufnr, lang)
    local blocks = {}
    local function add(tree)
        for child_lang, child in pairs(tree:children()) do
            for _, region in ipairs(child:included_regions()) do
                local first, last = region[1], region[#region]
                -- A region ending at column 0 ends on the line before.
                local last_row = last and (last[5] == 0 and last[4] - 1 or last[4])
                if first and first[1] < last_row then
                    table.insert(blocks, { first[1], last_row, child_lang })
                end
            end
            add(child)
        end
    end
    local parser = lang and vim.treesitter.get_parser(bufnr, lang, { error = false })
    if parser then
        add(parser)
    end
    return blocks
end

-- How deleted lines are drawn. The key changes whenever any of it does.
function Buffer:deleted_style()
    local bufnr, winid = self.bufnr, self:display_window()
    local style = {
        leftcol = vim.fn.getwininfo(winid)[1].leftcol,
        tabstop = vim.bo[bufnr].tabstop,
        lang = vim.treesitter.language.get_lang(vim.bo[bufnr].filetype),
        -- Before the sign, a space like statuscolumns start with, else Neovim's fold column.
        layout = vim.wo[winid].statuscolumn ~= "" and { lead = 1, statuscolumn = true }
            or { lead = tonumber(vim.wo[winid].foldcolumn) or 0, statuscolumn = false },
    }
    -- What the window has after the rows' gutter, at least the lead and the sign.
    style.row_width = vim.wo[winid].wrap
        and vim.api.nvim_win_get_width(winid)
            - math.max(
                self.gutter_width,
                style.layout.lead + vim.fn.strdisplaywidth(sign_text(false))
            )
    style.blocks = injected_blocks(bufnr, style.lang)
    local parts = {
        style.leftcol,
        style.tabstop,
        style.lang or "",
        self.gutter_width,
        style.layout.lead,
        tostring(style.layout.statuscolumn),
        vim.o.columns,
        tostring(style.row_width),
    }
    for _, block in ipairs(style.blocks) do
        table.insert(parts, table.concat(block, ","))
    end
    style.key = table.concat(parts, " ")
    return style
end

-- The language of lines deleted above the row, and how many lines of it are above and below.
local function lang_at(row, style)
    local lang, lines_above, lines_below = style.lang, math.huge, math.huge
    for _, block in ipairs(style.blocks) do
        local first_row, last_row = block[1], block[2]
        if row - 1 >= first_row and row - 1 <= last_row or row >= first_row and row <= last_row then
            lang, lines_above, lines_below =
                block[3], math.max(row - first_row, 0), math.max(last_row - row + 1, 0)
        end
    end
    return lang, lines_above, lines_below
end

function Buffer:syntax_state(text)
    self.syntax_states[text] = self.syntax_states[text] or syntax.new_state()
    return self.syntax_states[text]
end

local function in_head_order(a, b)
    return a.position == b.position and a.index < b.index or a.position < b.position
end

-- Deleted lines by the row they are drawn at, in HEAD order: committed ones from the base, uncommitted ones from
-- HEAD. Marks which lines of each Text are shown deleted, to highlight nearby ones in one parse.
function Buffer:deleted_by_row()
    local by_row = {}
    for _, diff in ipairs({ self.from_base, self.from_head }) do
        self:syntax_state(diff.old_text).shown_deleted = {}
    end
    for uncommitted, diff in pairs({ [false] = self.from_base, [true] = self.from_head }) do
        local shown_deleted = self:syntax_state(diff.old_text).shown_deleted
        -- Without committed deletions, the base has none to show.
        local none = not uncommitted and next(self.committed_positions) == nil
        for old_line, index, row in diff:each_deleted_line() do
            local position = not none
                and (uncommitted and old_line or self.committed_positions[old_line])
            if position then
                shown_deleted[old_line] = true
                by_row[row] = by_row[row] or {}
                table.insert(by_row[row], {
                    old_line = old_line,
                    index = index,
                    position = position,
                    uncommitted = uncommitted,
                    text = diff.old_text,
                    line = diff.old_text:line(old_line),
                })
            end
        end
    end
    for _, deleted in pairs(by_row) do
        if #deleted > 1 then
            table.sort(deleted, in_head_order)
        end
    end
    return by_row
end

-- Reused for every mark, as most hold a line or two.
local content_parts = {}

-- What a deleted-lines mark shows, to tell whether an existing one still matches.
local function mark_content(deleted, above, lang)
    local count = 1
    content_parts[1] = (above and "^" or "v") .. (lang or "")
    for _, line in ipairs(deleted) do
        content_parts[count + 1] = line.uncommitted and "\n+" or "\n-"
        content_parts[count + 2] = line.line
        count = count + 2
    end
    return table.concat(content_parts, "", 1, count)
end

function Buffer:deleted_line_rows(deleted, style, lang, lines_above, lines_below)
    local state = self:syntax_state(deleted.text)
    local highlights = lang
            and syntax.highlight(
                deleted.text,
                state,
                lang,
                deleted.old_line,
                lines_above,
                lines_below
            )
        or {}
    local rows = deleted_text_chunks(
        deleted.line,
        highlights,
        deleted.uncommitted,
        style.leftcol,
        style.tabstop,
        style.row_width
    )
    for i, row in ipairs(rows) do
        rows[i] = vim.list_extend(
            self:gutter(deleted.uncommitted, "Delete", config.options.signs.deleted_number),
            row
        )
    end
    return rows
end

-- Keeps marks already showing the right lines in the right place.
function Buffer:draw_deleted_lines()
    local bufnr = self.bufnr
    -- Kept once measured: right after an edit, a statuscolumn is too narrow until the redraw.
    if not self.gutter_width then
        self.gutter_width, self.number_padding, self.gutter_measured =
            measure_gutter(self:display_window(), bufnr)
    end
    local style = self:deleted_style()
    if self.style_key ~= style.key then
        vim.api.nvim_buf_clear_namespace(bufnr, deleted_namespace, 0, -1)
        self.style_key, self.deleted_marks, self.gutter_layout = style.key, {}, style.layout
    end
    -- By row and content.
    local existing, drawn = {}, {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, deleted_namespace, 0, -1, {})) do
        existing[mark[2] .. self.deleted_marks[mark[1]]] = mark[1]
    end
    local line_count = vim.api.nvim_buf_line_count(bufnr)
    for row, deleted in pairs(self:deleted_by_row()) do
        local above = row < line_count
        row = above and row or line_count - 1
        local lang, lines_above, lines_below
        if style.lang then
            lang, lines_above, lines_below = lang_at(row, style)
        end
        local content = mark_content(deleted, above, lang)
        local id = existing[row .. content]
        if not id or drawn[id] then
            local virt_lines = {}
            for _, line in ipairs(deleted) do
                vim.list_extend(
                    virt_lines,
                    self:deleted_line_rows(line, style, lang, lines_above, lines_below)
                )
            end
            id = vim.api.nvim_buf_set_extmark(bufnr, deleted_namespace, row, 0, {
                virt_lines = virt_lines,
                virt_lines_above = above,
                virt_lines_leftcol = true,
                -- Keeps lines inserted at the mark, like an undone delete, below the deleted lines.
                right_gravity = false,
            })
        end
        drawn[id] = content
    end
    local removed = false
    for id in pairs(self.deleted_marks) do
        if not drawn[id] then
            vim.api.nvim_buf_del_extmark(bufnr, deleted_namespace, id)
            removed = true
        end
    end
    self.deleted_marks = drawn
    -- Neovim can keep where the window ended from before virtual lines went, so G stopped short of the cursor.
    if removed then
        vim.api.nvim__redraw({ buf = bufnr, valid = false })
    end
end

-- The count-th hunk start after or before the cursor, else the last there is.
function Buffer:jump_to_hunk(forward)
    local cursor_line, starts = vim.api.nvim_win_get_cursor(0)[1], {}
    for _, hunk in ipairs(self.from_base.hunks) do
        local line = math.max(hunk.new_start, 1)
        if forward and line > cursor_line then
            table.insert(starts, line)
        elseif not forward and line < cursor_line then
            table.insert(starts, 1, line)
        end
    end
    local target = starts[math.min(vim.v.count1, #starts)]
    if target then
        vim.api.nvim_win_set_cursor(0, { target, 0 })
    end
end

return Buffer
