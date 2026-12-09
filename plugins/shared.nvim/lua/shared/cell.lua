-- A one cell float of text, drawn over a cell another window draws wrong, like a separator or a marker over a rail.
---@class shared.Cell
---@field group string? The text's group, unless given on show
---@field zindex integer Over what it covers
---@field winid integer? Once shown
local Cell = {}
Cell.__index = Cell

-- The group the text is in, and the zindex over what it covers.
function Cell.new(opts)
    return setmetatable({ group = opts.group, zindex = opts.zindex or 1 }, Cell)
end

function Cell:is_valid()
    return self.winid ~= nil and vim.api.nvim_win_is_valid(self.winid)
end

-- The text at the position, a float config's relative, win, row and col, in the group or the cell's.
function Cell:show(text, position, group)
    local config = vim.tbl_extend("force", position, {
        width = 1,
        height = 1,
        focusable = false,
        style = "minimal",
        border = "none",
        zindex = self.zindex,
        hide = false,
        -- Lets mouse clicks and drags through to what is under it.
        mouse = false,
    })
    if not self:is_valid() then
        local buf = vim.api.nvim_create_buf(false, true)
        vim.bo[buf].bufhidden = "wipe"
        config.noautocmd = true
        self.winid = vim.api.nvim_open_win(buf, false, config)
    else
        vim.api.nvim_win_set_config(self.winid, config)
    end
    local buf = vim.api.nvim_win_get_buf(self.winid)
    if vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] ~= text then
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { text })
    end
    group = group or self.group
    local highlight = ("Normal:%s,NormalNC:%s,NormalFloat:%s"):format(group, group, group)
    if vim.wo[self.winid].winhighlight ~= highlight then
        vim.wo[self.winid].winhighlight = highlight
    end
end

function Cell:hide()
    if self:is_valid() then
        vim.api.nvim_win_set_config(self.winid, { hide = true })
    end
end

function Cell:close()
    if self:is_valid() then
        vim.api.nvim_win_close(self.winid, true)
    end
    self.winid = nil
end

return Cell
