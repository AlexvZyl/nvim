local ui2 = require("vim._core.ui2")

local T = {}

local function show_cmdline(firstc, text)
    ui2.check_targets()
    require("vim._core.ui2.cmdline").cmdline_show({ { 0, text } }, #text, firstc, "", 0, 1, 0)
end

-- The float that is none of the ui2 ones.
local function filler_config()
    local own = vim.tbl_values(ui2.wins)
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        local config = vim.api.nvim_win_get_config(win)
        if config.relative == "laststatus" and not vim.tbl_contains(own, win) then
            return config
        end
    end
end

local function hide_cmdline()
    require("vim._core.ui2.cmdline").cmdline_hide(1, false)
end

function T.setup_hides_the_cmdline()
    assert(vim.o.cmdheight == 0, vim.o.cmdheight)
end

function T.messages_show_bottom_left_without_a_border()
    vim.notify("hello")
    vim.wait(1000, function()
        return vim.api.nvim_buf_get_lines(ui2.bufs.msg, 0, -1, false)[1] == "hello"
    end, 1)
    local config = vim.api.nvim_win_get_config(ui2.wins.msg)
    assert(
        vim.api.nvim_buf_get_lines(ui2.bufs.msg, 0, -1, false)[1] == "hello"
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

function T.the_cmdline_is_over_the_statusline_from_the_offset_in_half_the_width_less_the_right_padding()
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
            and config.width == 48,
        vim.inspect({ cmdheight, config })
    )
end

function T.the_right_padding_is_a_window_beside_the_cmdline_until_it_closes()
    show_cmdline("/", "x")
    local shown = filler_config()
    hide_cmdline()
    local hidden = filler_config().hide
    assert(
        not shown.hide and shown.col == 58 and shown.width == 2 and shown.height == 1 and hidden,
        vim.inspect({ shown, hidden })
    )
end

function T.the_cmdline_width_stops_at_the_right_edge_and_the_offset_can_be_a_function()
    local options = require("messages.config").options.cmdline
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
    assert(config.col == 70 and config.width == 28, vim.inspect(config))
end

function T.no_right_padding_has_no_window_beside_the_cmdline()
    local options = require("messages.config").options.cmdline
    options.padding.right = 0
    show_cmdline("/", "x")
    local config = vim.api.nvim_win_get_config(ui2.wins.cmd)
    local filler = filler_config()
    hide_cmdline()
    options.padding.right = 2
    assert(config.width == 50 and (not filler or filler.hide), vim.inspect({ config, filler }))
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
            and details.hl_group == "MessagesCmdlineIcon",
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
                and details.hl_group == "MessagesCmdlineIcon",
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

function T.the_cmdline_window_is_padded_and_conceals()
    show_cmdline(":", "x")
    local win = ui2.wins.cmd
    local statuscolumn, conceallevel, winhl = vim.wo[win].statuscolumn, vim.wo[win].conceallevel, vim.wo[win].winhighlight
    hide_cmdline()
    assert(
        statuscolumn == "  " and conceallevel == 2 and winhl:find("LineNr:MsgArea", 1, true),
        vim.inspect({ statuscolumn, conceallevel, winhl })
    )
end

function T.the_icon_highlight_links_to_special()
    local hl = vim.api.nvim_get_hl(0, { name = "MessagesCmdlineIcon" })
    assert(hl.link == "Special", vim.inspect(hl))
end

function T.messages_highlight_links_to_normal_float_and_applies_to_the_msg_window()
    local hl = vim.api.nvim_get_hl(0, { name = "MessagesMsg" })
    vim.notify("styled")
    vim.wait(1000, function()
        return vim.api.nvim_buf_get_lines(ui2.bufs.msg, 0, -1, false)[1] == "styled"
    end, 1)
    local winhl = vim.wo[ui2.wins.msg].winhighlight
    assert(hl.link == "NormalFloat" and winhl:find("NormalFloat:MessagesMsg", 1, true), vim.inspect({ hl, winhl }))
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
    assert(cfg.border == "none" and winhl:find("MessagesMsg", 1, true), vim.inspect({ cfg.border, winhl }))
end

return T
