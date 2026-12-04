local ui2 = require("vim._core.ui2")

local T = {}

local function show_cmdline(firstc, text)
    ui2.check_targets()
    require("vim._core.ui2.cmdline").cmdline_show({ { 0, text } }, #text, firstc, "", 0, 1, 0)
end

local function hide_cmdline()
    require("vim._core.ui2.cmdline").cmdline_hide(1, false)
end

function T.setup_hides_the_cmdline()
    assert(vim.o.cmdheight == 0, vim.o.cmdheight)
end

function T.messages_show_bottom_left_without_a_border()
    vim.notify("hello")
    -- The last line, as stable keeps earlier messages above it.
    local function last_line()
        return vim.api.nvim_buf_get_lines(ui2.bufs.msg, -2, -1, false)[1]
    end
    vim.wait(1000, function()
        return last_line() == "hello"
    end, 1)
    local config = vim.api.nvim_win_get_config(ui2.wins.msg)
    assert(
        last_line() == "hello"
            and config.relative == "laststatus"
            and config.anchor == "SW"
            and config.col == 0
            and config.border == "none",
        vim.inspect(config)
    )
end

function T.messages_go_after_the_timeout()
    vim.notify("gone soon")
    vim.wait(1000, function()
        return not vim.api.nvim_win_get_config(ui2.wins.msg).hide
    end, 1)
    assert(not vim.api.nvim_win_get_config(ui2.wins.msg).hide, "Not shown")
    vim.wait(1000, function()
        return vim.api.nvim_win_get_config(ui2.wins.msg).hide
    end, 10)
    assert(vim.api.nvim_win_get_config(ui2.wins.msg).hide)
end

function T.the_cmdline_is_over_the_statusline_from_the_offset_in_half_the_width()
    show_cmdline("/", "x")
    local config = vim.api.nvim_win_get_config(ui2.wins.cmd)
    local cmdheight = vim.o.cmdheight
    hide_cmdline()
    assert(
        cmdheight == 0
            and config.relative == "laststatus"
            and config.anchor == "SW"
            and config.row == 1
            and config.col == 10
            and config.width == 50,
        vim.inspect({ cmdheight, config })
    )
end

function T.the_cmdline_width_stops_at_the_right_edge_and_the_offset_can_be_a_function()
    local options = require("ui.config").options.cmdline
    local original = vim.deepcopy(options)
    options.width, options.offset = 200, function()
        return 70
    end
    show_cmdline("/", "x")
    local config = vim.api.nvim_win_get_config(ui2.wins.cmd)
    hide_cmdline()
    for key, value in pairs(original) do
        options[key] = value
    end
    assert(config.col == 70 and config.width == 30, vim.inspect(config))
end

function T.the_cmdline_colon_is_concealed_as_the_icon_followed_by_a_space()
    show_cmdline(":", "echo")
    local line = vim.api.nvim_buf_get_lines(ui2.bufs.cmd, 0, -1, false)[1]
    local marks = vim.api.nvim_buf_get_extmarks(ui2.bufs.cmd, -1, 0, -1, { details = true })
    hide_cmdline()
    local details
    for _, mark in ipairs(marks) do
        if mark[4].conceal then
            details = mark[4]
        end
    end
    assert(
        line:find("^: echo")
            and details
            and details.conceal == "\u{eb70}"
            and details.end_col == 1
            and details.hl_group == "UiCmdlineIcon",
        vim.inspect({ line, marks })
    )
end

function T.search_prompts_are_concealed_as_their_icons()
    for firstc, expected in pairs({ ["/"] = "\u{eb6e}", ["?"] = "\u{eb71}" }) do
        show_cmdline(firstc, "foo")
        local line = vim.api.nvim_buf_get_lines(ui2.bufs.cmd, 0, -1, false)[1]
        local marks = vim.api.nvim_buf_get_extmarks(ui2.bufs.cmd, -1, 0, -1, { details = true })
        hide_cmdline()
        local details
        for _, mark in ipairs(marks) do
            if mark[4].conceal then
                details = mark[4]
            end
        end
        assert(
            line:sub(1, 5) == firstc .. " foo"
                and details
                and details.conceal == expected
                and details.end_col == 1
                and details.hl_group == "UiCmdlineIcon",
            vim.inspect({ firstc, line, marks })
        )
    end
end

function T.other_prompts_keep_their_character()
    show_cmdline("=", "foo")
    local line = vim.api.nvim_buf_get_lines(ui2.bufs.cmd, 0, -1, false)[1]
    hide_cmdline()
    assert(line:find("^=foo"), line)
end

function T.the_cmdline_window_conceals()
    show_cmdline(":", "x")
    local conceallevel = vim.wo[ui2.wins.cmd].conceallevel
    hide_cmdline()
    assert(conceallevel == 2, vim.inspect(conceallevel))
end

function T.the_icon_highlight_links_to_special()
    local hl = vim.api.nvim_get_hl(0, { name = "UiCmdlineIcon" })
    assert(hl.link == "Special", vim.inspect(hl))
end

function T.messages_highlight_links_to_normal_float_and_applies_to_the_msg_window()
    local hl = vim.api.nvim_get_hl(0, { name = "UiMsg" })
    vim.notify("styled")
    vim.wait(1000, function()
        return vim.api.nvim_buf_get_lines(ui2.bufs.msg, 0, -1, false)[1] == "styled"
    end, 1)
    local winhl = vim.wo[ui2.wins.msg].winhighlight
    assert(
        hl.link == "NormalFloat" and winhl:find("NormalFloat:UiMsg", 1, true),
        vim.inspect({ hl, winhl })
    )
end

function T.messages_keep_no_border_and_highlight_when_recreated_inside_filetype()
    vim.notify("before")
    vim.wait(1000, function()
        return vim.api.nvim_buf_get_lines(ui2.bufs.msg, 0, -1, false)[1] == "before"
    end, 1)
    vim.api.nvim_win_close(ui2.wins.msg, true)
    local augroup = vim.api.nvim_create_augroup("test_nested_ft", { clear = true })
    vim.api.nvim_create_autocmd("FileType", {
        group = augroup,
        pattern = "test_nested",
        once = true,
        callback = function()
            vim.notify("nested")
        end,
    })
    vim.bo[vim.api.nvim_create_buf(false, true)].filetype = "test_nested"
    vim.wait(1000, function()
        return vim.api.nvim_buf_get_lines(ui2.bufs.msg, 0, -1, false)[1] == "nested"
    end, 1)
    local cfg = vim.api.nvim_win_get_config(ui2.wins.msg)
    local winhl = vim.wo[ui2.wins.msg].winhighlight
    assert(
        cfg.border == "none" and winhl:find("UiMsg", 1, true),
        vim.inspect({ cfg.border, winhl })
    )
end

function T.undo_and_redo_messages_are_hidden_by_default()
    vim.cmd.enew()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one" })
    vim.o.undolevels = vim.o.undolevels
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two" })
    vim.cmd("undo")
    vim.cmd("redo")
    vim.cmd("redo")
    vim.wait(100)
    local hidden = not vim.api.nvim_win_is_valid(ui2.wins.msg)
        or vim.api.nvim_win_get_config(ui2.wins.msg).hide
    assert(hidden, "undo/redo message was shown")
end

function T.undo_messages_show_when_hide_undo_is_false()
    local options = require("ui.config").options
    options.hide_undo = false
    local ok, err = pcall(function()
        local messages = require("vim._core.ui2.messages")
        ui2.check_targets()
        messages.msg_show(
            "undo",
            { { 0, "1 line less; before #3  0 seconds ago", 0 } },
            false,
            false,
            false,
            1001,
            ""
        )
        local lines = vim.api.nvim_buf_get_lines(ui2.bufs.msg, 0, -1, false)
        assert(
            vim.deep_equal(lines, { "1 line less; before #3  0 seconds ago" }),
            vim.inspect(lines)
        )
    end)
    options.hide_undo = true
    assert(ok, err)
end

return T
