local M = {}

function M.row(buttons, opts)
    opts = opts or {}
    local left, right = " ", " "
    if type(opts.edges) == "string" then
        left, right = opts.edges, opts.edges
    elseif type(opts.edges) == "table" then
        left, right =
            opts.edges.left or opts.edges[1] or "", opts.edges.right or opts.edges[2] or ""
    end
    local gap = string.rep(" ", opts.gap or 1)
    local gap_width = vim.api.nvim_strwidth(gap)
    local chunks, ranges, col, byte = {}, {}, 0, 0
    for i, button in ipairs(buttons) do
        if i > 1 and #gap > 0 then
            table.insert(chunks, { gap, opts.gap_group })
            col = col + gap_width
            byte = byte + #gap
        end
        local text = left .. button.text .. right
        local width = vim.api.nvim_strwidth(text)
        local group = button.id == opts.selected and opts.selected_group or opts.group
        table.insert(chunks, { text, group })
        ranges[button.id] = { col = col, byte = byte, width = width }
        col = col + width
        byte = byte + #text
    end
    return { chunks = chunks, width = col, ranges = ranges }
end

function M.step(buttons, selected, delta)
    if #buttons == 0 then
        return nil
    end
    local index = 1
    for i, button in ipairs(buttons) do
        if button.id == selected then
            index = i
            break
        end
    end
    return buttons[math.max(1, math.min(#buttons, index + delta))].id
end

function M.at(row, col)
    for id, range in pairs(row.ranges) do
        if col >= range.col and col < range.col + range.width then
            return id
        end
    end
end

function M.write(bufnr, namespace, row)
    local parts = {}
    for _, chunk in ipairs(row.chunks) do
        table.insert(parts, chunk[1])
    end
    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { table.concat(parts) })
    vim.bo[bufnr].modifiable = false
    vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    local byte = 0
    for _, chunk in ipairs(row.chunks) do
        local len = #chunk[1]
        if chunk[2] and len > 0 then
            vim.api.nvim_buf_set_extmark(
                bufnr,
                namespace,
                0,
                byte,
                { end_col = byte + len, hl_group = chunk[2] }
            )
        end
        byte = byte + len
    end
end

return M
