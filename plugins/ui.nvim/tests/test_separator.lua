local T = {}

local separator = require("ui.separator")
local ui2 = require("vim._core.ui2")

local function floats()
    local own = vim.tbl_values(ui2.wins)
    return vim.tbl_filter(function(win)
        return vim.api.nvim_win_get_config(win).relative ~= "" and not vim.tbl_contains(own, win)
    end, vim.api.nvim_tabpage_list_wins(0))
end

-- Windows with a winbar, split side by side, then the separator floats updated.
local function split(count)
    vim.cmd("silent! only")
    vim.cmd.enew()
    vim.wo.winbar = "bar"
    for _ = 2, count do
        vim.cmd("vsplit")
    end
    separator.update()
end

local function reset()
    require("ui").setup({ timeout = 200, cmdline = { offset = 10 } })
    vim.cmd("silent! only")
    vim.wo.winbar = ""
end

-- Runs with the separator on, and off again after, whatever the test does.
local function with_separator(fn)
    require("ui").setup({ timeout = 200, cmdline = { offset = 10 }, winbar_separator = true })
    local ok, err = pcall(fn)
    reset()
    assert(ok, err)
end

function T.it_is_off_by_default()
    reset()
    split(2)
    local count = #floats()
    reset()
    assert(count == 0, count)
end

function T.a_split_gets_one_float_over_its_separator()
    with_separator(function()
        split(2)
        local wins = floats()
        assert(#wins == 1, #wins)
        local config = vim.api.nvim_win_get_config(wins[1])
        local left = vim.api.nvim_win_get_width(vim.fn.win_getid(1))
        assert(config.row == 0 and config.col == left, vim.inspect(config))
        assert(config.width == 1 and config.height == 1 and config.focusable == false)
    end)
end

function T.the_float_has_the_background_of_the_winbar_and_the_color_of_the_separator()
    with_separator(function()
        vim.api.nvim_set_hl(
            0,
            "WinBar",
            { fg = "#ffffff", bg = "#112233", underline = true, sp = "#334455", bold = true }
        )
        vim.api.nvim_set_hl(0, "WinSeparator", { fg = "#00aa00", bg = "#aa0000" })
        split(2)
        local hl = vim.api.nvim_get_hl(0, { name = "WinBarSeparator" })
        assert(hl.bg == 0x112233 and hl.fg == 0x00aa00, vim.inspect(hl))
        assert(hl.underline == true and hl.sp == 0x334455 and hl.bold == true, vim.inspect(hl))
        local win = floats()[1]
        assert(
            vim.wo[win].winhighlight:find("NormalFloat:WinBarSeparator", 1, true),
            vim.wo[win].winhighlight
        )
    end)
end

function T.the_float_has_no_border()
    with_separator(function()
        local winborder = vim.o.winborder
        vim.o.winborder = "rounded"
        split(2)
        local config = vim.api.nvim_win_get_config(floats()[1])
        vim.o.winborder = winborder
        assert(
            config.border == nil or config.border == "none" or #config.border == 0,
            vim.inspect(config.border)
        )
    end)
end

function T.the_float_shows_the_configured_separator_character()
    with_separator(function()
        local fillchars = vim.o.fillchars
        vim.o.fillchars = "vert:▕"
        split(2)
        local win = floats()[1]
        local line = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
        vim.o.fillchars = fillchars
        assert(#line == 1 and line[1] == "▕", vim.inspect(line))
    end)
end

function T.the_highlight_follows_the_winbar_on_update()
    with_separator(function()
        split(2)
        vim.api.nvim_set_hl(0, "WinBar", { bg = "#445566" })
        separator.update()
        local hl = vim.api.nvim_get_hl(0, { name = "WinBarSeparator" })
        assert(hl.bg == 0x445566, vim.inspect(hl))
    end)
end

function T.each_separator_gets_a_float()
    with_separator(function()
        split(3)
        local count = #floats()
        assert(count == 2, count)
    end)
end

function T.the_last_window_has_no_separator()
    with_separator(function()
        split(1)
        local count = #floats()
        assert(count == 0, count)
    end)
end

function T.windows_without_a_winbar_get_none()
    with_separator(function()
        split(2)
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            vim.wo[win].winbar = ""
        end
        separator.update()
        local count = #floats()
        assert(count == 0, count)
    end)
end

function T.closing_a_window_removes_its_float()
    with_separator(function()
        split(2)
        vim.cmd("close")
        separator.update()
        local count = #floats()
        assert(count == 0, count)
    end)
end

function T.a_resize_moves_the_float()
    with_separator(function()
        split(2)
        vim.cmd("vertical resize 20")
        separator.update()
        local config = vim.api.nvim_win_get_config(floats()[1])
        local width = vim.api.nvim_win_get_width(0)
        local col = vim.fn.win_screenpos(0)[2] - 1 + width
        assert(config.col == col, vim.inspect({ config.col, col }))
    end)
end

function T.splits_update_it_by_themselves()
    with_separator(function()
        vim.cmd("silent! only")
        vim.cmd.enew()
        vim.wo.winbar = "bar"
        vim.cmd("vsplit")
        vim.wait(200, function()
            return #floats() == 1
        end)
        local count = #floats()
        assert(count == 1, count)
    end)
end

function T.opting_out_removes_the_floats()
    with_separator(function()
        split(2)
        require("ui").setup({ timeout = 200, cmdline = { offset = 10 } })
        local count = #floats()
        vim.cmd("vsplit")
        vim.wait(100)
        assert(count == 0 and #floats() == 0, vim.inspect({ count, #floats() }))
    end)
end

function T.floating_windows_get_no_float()
    with_separator(function()
        split(1)
        local win = vim.api.nvim_open_win(
            vim.api.nvim_create_buf(false, true),
            false,
            { relative = "editor", row = 1, col = 1, width = 10, height = 2 }
        )
        vim.wo[win].winbar = "bar"
        separator.update()
        local count = #floats()
        vim.api.nvim_win_close(win, true)
        assert(count == 1, count)
    end)
end

return T
