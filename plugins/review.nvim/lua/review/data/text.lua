-- Text is a string with where each line starts. Only starts are stored, as a line ends 2 bytes before the next
-- starts, skipping its newline. That halves the memory.
---@class Text
---@field data string
---@field line_starts integer[]? First byte of each line, then one past the end for the last line to end at. Nil until indexed.
---@field read_lines table<integer, string>? Lines already read, as deleted lines are read on every render
local Text = {}
Text.__index = Text

function Text.new(data)
    return setmetatable({ data = data }, Text)
end

-- The buffer's lines as written to disk, like git has them but for carriage returns.
function Text.written(bufnr, lines)
    -- An empty buffer still has one empty line.
    if
        #lines == 1
        and lines[1] == ""
        and vim.api.nvim_buf_call(bufnr, vim.fn.wordcount).bytes == 0
    then
        return ""
    end
    return (vim.bo[bufnr].bomb and "\239\187\191" or "")
        .. table.concat(lines, "\n")
        .. (vim.bo[bufnr].eol and "\n" or "")
end

-- Finds where lines start, split at "\n" like vim.split: a trailing newline gives a last, empty line. Only Texts
-- whose lines are read need it, so a buffer's Text, which is only diffed, is never indexed.
function Text:index_lines()
    if self.line_starts then
        return self
    end
    local data, line_starts, start = self.data, {}, 1
    while true do
        line_starts[#line_starts + 1] = start
        local newline = data:find("\n", start, true)
        if not newline then
            break
        end
        start = newline + 1
    end
    -- As if the text ended in a newline, so the last line ends like the others.
    line_starts[#line_starts + 1] = #data + 2
    self.line_starts, self.read_lines = line_starts, {}
    return self
end

-- The last byte of the line, before its newline. Below its start when the line is empty.
function Text:line_end(i)
    return self:index_lines().line_starts[i + 1] - 2
end

function Text:line_count()
    return #self:index_lines().line_starts - 1
end

function Text:line(i)
    self:index_lines()
    local line = self.read_lines[i]
    if not line then
        line = self.data:sub(self.line_starts[i], self:line_end(i))
        self.read_lines[i] = line
    end
    return line
end

function Text:line_length(i)
    return self:line_end(i) - self:index_lines().line_starts[i] + 1
end

-- Lines first to last as one string, joined by their newlines.
function Text:range(first, last)
    return self.data:sub(self:index_lines().line_starts[first], self:line_end(last))
end

return Text
