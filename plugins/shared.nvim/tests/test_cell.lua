local Cell = require("shared.cell")

local T = {}

local function floats()
    return vim.tbl_filter(function(win)
        return vim.api.nvim_win_get_config(win).relative ~= ""
    end, vim.api.nvim_list_wins())
end

function T.shows_the_text_in_the_group_at_the_position_without_focus()
    local cell = Cell.new({ group = "Search", zindex = 40 })
    local current = vim.api.nvim_get_current_win()
    cell:show("x", { relative = "editor", row = 2, col = 3 })
    local win = floats()[1]
    local config = vim.api.nvim_win_get_config(win)
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
    local highlight = vim.wo[win].winhighlight
    cell:close()
    assert(vim.api.nvim_get_current_win() == current)
    assert(
        config.row == 2
            and config.col == 3
            and config.width == 1
            and config.height == 1
            and config.zindex == 40
            and not config.focusable
            and not config.hide,
        vim.inspect(config)
    )
    assert(vim.deep_equal(lines, { "x" }), vim.inspect(lines))
    assert(highlight:find("NormalFloat:Search", 1, true), highlight)
end

function T.showing_again_moves_and_redraws_the_same_window()
    local cell = Cell.new({ group = "Search" })
    cell:show("x", { relative = "editor", row = 0, col = 0 })
    local first = floats()[1]
    cell:show("y", { relative = "editor", row = 1, col = 4 })
    local wins = floats()
    local config = vim.api.nvim_win_get_config(wins[1])
    local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins[1]), 0, -1, false)
    cell:close()
    assert(#wins == 1 and wins[1] == first, vim.inspect(wins))
    assert(config.row == 1 and config.col == 4, vim.inspect(config))
    assert(vim.deep_equal(lines, { "y" }), vim.inspect(lines))
end

function T.hiding_keeps_the_window_and_closing_removes_it()
    local cell = Cell.new({ group = "Search" })
    cell:hide()
    cell:show("x", { relative = "editor", row = 0, col = 0 })
    cell:hide()
    local win = floats()[1]
    local hidden = vim.api.nvim_win_get_config(win).hide
    cell:close()
    cell:close()
    assert(hidden == true)
    assert(#floats() == 0, vim.inspect(floats()))
end

function T.the_group_can_change()
    local cell = Cell.new({ group = "Search" })
    cell:show("x", { relative = "editor", row = 0, col = 0 }, "Visual")
    local highlight = vim.wo[floats()[1]].winhighlight
    cell:close()
    assert(highlight:find("NormalFloat:Visual", 1, true), highlight)
end

return T
