-- Diff is how one Text changed into another.

---@class Hunk
---@field old_start integer
---@field old_count integer
---@field new_start integer The line before it when new_count is 0
---@field new_count integer

---@class Diff
---@field old_text Text
---@field new_text Text
---@field hunks Hunk[] In file order
local Diff = {}
Diff.__index = Diff

-- Lines around an edit diffed again with it, so hunks near it can shift like in a full diff.
local MARGIN_LINES = 20

-- Adds the hunks of old_data to new_data, numbered from old_first and new_first.
local function add_hunks(hunks, old_data, new_data, old_first, new_first)
    for _, hunk in
        ipairs(
            vim.text.diff(old_data, new_data, { result_type = "indices", indent_heuristic = true })
        )
    do
        local old_start, old_count, new_start, new_count = unpack(hunk)
        hunks[#hunks + 1] = {
            old_start = old_start + old_first - 1,
            old_count = old_count,
            new_start = new_start + new_first - 1,
            new_count = new_count,
        }
    end
end

function Diff.new(old, new)
    local hunks = {}
    add_hunks(hunks, old.data, new.data, 1, 1)
    return setmetatable({ old_text = old, new_text = new, hunks = hunks }, Diff)
end

-- Lines first to last with their newlines, as diffed.
local function lines_of(text, first, last)
    local count = text:line_count()
    if last < first then
        return ""
    end
    return text:range(first, math.min(last, count)) .. (last < count and "\n" or "")
end

-- The diff to new, whose lines first to new_last replaced first to last of new_text. Diffs only those lines and the
-- hunks near them, as a full diff of a long file takes milliseconds on every edit.
function Diff:edited(new, first, last, new_last)
    local hunks = self.hunks
    local region_first, region_last = first - MARGIN_LINES, last + MARGIN_LINES
    -- Widened over the hunks it touches, so the lines around it are unchanged and map to old_text.
    repeat
        local widened = false
        for _, hunk in ipairs(hunks) do
            local hunk_first, hunk_last = hunk.new_start, hunk.new_start + hunk.new_count
            if
                hunk_last >= region_first - 1
                and hunk_first <= region_last + 1
                and (hunk_first < region_first or hunk_last > region_last)
            then
                region_first = math.min(region_first, hunk_first)
                region_last = math.max(region_last, hunk_last)
                widened = true
            end
        end
    until not widened
    region_first = math.max(region_first, 1)
    region_last = math.min(region_last, self.new_text:line_count())
    -- Old lines minus new ones before the region and before its end, to map its first and last line to old_text.
    local edited, after, offset_before, offset_after = {}, {}, 0, 0
    local shift = new_last - last
    for _, hunk in ipairs(hunks) do
        local change = hunk.old_count - hunk.new_count
        if hunk.new_start + hunk.new_count < region_first - 1 then
            table.insert(edited, hunk)
            offset_before, offset_after = offset_before + change, offset_after + change
        elseif hunk.new_start > region_last + 1 then
            table.insert(after, shift == 0 and hunk or {
                old_start = hunk.old_start,
                old_count = hunk.old_count,
                new_start = hunk.new_start + shift,
                new_count = hunk.new_count,
            })
        else
            offset_after = offset_after + change
        end
    end
    add_hunks(
        edited,
        lines_of(self.old_text, region_first + offset_before, region_last + offset_after),
        lines_of(new, region_first, region_last + shift),
        region_first + offset_before,
        region_first
    )
    vim.list_extend(edited, after)
    return setmetatable({ old_text = self.old_text, new_text = new, hunks = edited }, Diff)
end

-- No changes, without diffing.
function Diff.unchanged(text)
    return setmetatable({ old_text = text, new_text = text, hunks = {} }, Diff)
end

-- Iterates the lines of new_text added or changed. An iterator, so nothing is built on every edit.
function Diff:each_added_line()
    local hunks, hunk_index, line, last = self.hunks, 0, 0, 0
    return function()
        while line >= last do
            hunk_index = hunk_index + 1
            local hunk = hunks[hunk_index]
            if not hunk then
                return nil
            end
            line, last = hunk.new_start - 1, hunk.new_start + hunk.new_count - 1
        end
        line = line + 1
        return line
    end
end

-- Iterates the lines of old_text deleted, in order, as: its line in old_text, its place in its hunk, and the 0-based
-- row of new_text it is drawn at. A pure deletion is drawn above the line after it.
function Diff:each_deleted_line()
    local hunks, hunk_index, index = self.hunks, 1, 0
    return function()
        local hunk = hunks[hunk_index]
        while hunk and index >= hunk.old_count do
            hunk_index, index = hunk_index + 1, 0
            hunk = hunks[hunk_index]
        end
        if not hunk then
            return nil
        end
        index = index + 1
        local row = hunk.new_count > 0 and hunk.new_start - 1 or hunk.new_start
        return hunk.old_start + index - 1, index, row
    end
end

-- Where each deleted line of old_text sits between new_text's lines: after the line before it, or before the lines replacing
-- it.
function Diff:deleted_positions()
    local positions = {}
    for _, hunk in ipairs(self.hunks) do
        local position = hunk.new_count == 0 and hunk.new_start + 0.5 or hunk.new_start - 0.5
        for index = 1, hunk.old_count do
            positions[hunk.old_start + index - 1] = position
        end
    end
    return positions
end

return Diff
