-- Where a line of one version of a file is in another, through their Diff.
local M = {}

-- The line of the diff's new text an old text line is, nil when the diff changed it.
function M.new_line(diff, old_line)
    local shift = 0
    for _, hunk in ipairs(diff.hunks) do
        -- Without old lines a hunk starts after the line before it.
        local first = hunk.old_count > 0 and hunk.old_start or hunk.old_start + 1
        if old_line < first then
            break
        elseif old_line < first + hunk.old_count then
            return nil
        end
        shift = shift + hunk.new_count - hunk.old_count
    end
    return old_line + shift
end

return M
