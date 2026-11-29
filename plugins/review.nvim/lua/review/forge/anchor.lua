-- Where a line of one version of a file is in another, through their Diff.
local M = {}

-- The line of the diff's new text an old text line is, and whether the diff changed it. A changed line gives the
-- first line that replaced it, or the line before where it was when nothing did.
function M.locate(diff, old_line)
    local shift = 0
    for _, hunk in ipairs(diff.hunks) do
        -- Without old lines a hunk starts after the line before it.
        local first = hunk.old_count > 0 and hunk.old_start or hunk.old_start + 1
        if old_line < first then
            break
        elseif old_line < first + hunk.old_count then
            return math.max(hunk.new_start, 1), true
        end
        shift = shift + hunk.new_count - hunk.old_count
    end
    return old_line + shift, false
end

-- The line of the diff's new text an old text line is, nil when the diff changed it.
function M.new_line(diff, old_line)
    local line, changed = M.locate(diff, old_line)
    return not changed and line or nil
end

return M
