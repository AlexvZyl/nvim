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

function Diff.new(old, new)
    local hunks = {}
    for _, hunk in
        ipairs(
            vim.text.diff(old.data, new.data, { result_type = "indices", indent_heuristic = true })
        )
    do
        local old_start, old_count, new_start, new_count = unpack(hunk)
        hunks[#hunks + 1] = {
            old_start = old_start,
            old_count = old_count,
            new_start = new_start,
            new_count = new_count,
        }
    end
    return setmetatable({ old_text = old, new_text = new, hunks = hunks }, Diff)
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
