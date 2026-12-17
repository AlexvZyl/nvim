local ui2 = require("vim._core.ui2")

local T = {}

local function show_cmdline(firstc, text, prompt)
    ui2.check_targets()
    require("vim._core.ui2.cmdline").cmdline_show(
        { { 0, text } },
        #text,
        firstc,
        prompt or "",
        0,
        1,
        0
    )
end

local function hide_cmdline()
    require("vim._core.ui2.cmdline").cmdline_hide(1, false)
end

-- Without a border, but a cell of padding either side in the message's colour.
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
    local hl, winhl = vim.api.nvim_get_hl(0, { name = "UiMsg" }), vim.wo[ui2.wins.msg].winhighlight
    assert(
        last_line() == "hello"
            and config.relative == "laststatus"
            and config.anchor == "SW"
            and config.col == 0,
        vim.inspect(config)
    )
    local padding = { "", "", "", { " ", "UiMsg" }, "", "", "", { " ", "UiMsg" } }
    assert(vim.deep_equal(config.border, padding), vim.inspect(config.border))
    -- In UiMsg, linked to NormalFloat.
    assert(
        hl.link == "NormalFloat" and winhl:find("NormalFloat:UiMsg", 1, true),
        vim.inspect({ hl, winhl })
    )
end

-- Like a spinner's message going shorter, which ui2 alone leaves at the longest width.
function T.a_message_replaced_by_a_shorter_one_shrinks_the_window()
    vim.api.nvim_echo({ { "a much longer message than the next" } }, false, { id = "shrink" })
    vim.api.nvim_echo({ { "short" } }, false, { id = "shrink" })
    local width = vim.api.nvim_win_get_width(ui2.wins.msg)
    assert(width == #"short", width)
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

function T.the_cmdline_is_over_the_statusline_from_the_offset_in_its_width()
    local width = math.floor(vim.o.columns * require("ui.config").options.cmdline.width)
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
            and config.width == width,
        vim.inspect({ cmdheight, config })
    )
end

function T.the_cmdline_is_centered_when_the_offset_is_nil()
    local options = require("ui.config").options.cmdline
    local original = options.offset
    options.offset = nil
    show_cmdline("/", "x")
    local config = vim.api.nvim_win_get_config(ui2.wins.cmd)
    hide_cmdline()
    options.offset = original
    local width = math.floor(vim.o.columns * options.width)
    assert(
        config.width == width and config.col == math.floor((vim.o.columns - width) / 2),
        vim.inspect(config)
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

-- 1 or more is cells, below it a share.
function T.a_cmdline_width_of_one_is_one_cell()
    local options = require("ui.config").options.cmdline
    local original = options.width
    options.width = 1
    show_cmdline("/", "x")
    local width = vim.api.nvim_win_get_config(ui2.wins.cmd).width
    hide_cmdline()
    options.width = original
    assert(width == 1, width)
end

-- As in a narrow terminal, where it ends at the right edge instead.
function T.an_offset_past_the_right_edge_still_shows_the_cmdline()
    local options = require("ui.config").options.cmdline
    local original = options.offset
    options.offset = vim.o.columns + 5
    local ok, err = pcall(show_cmdline, "/", "x")
    local config = vim.api.nvim_win_get_config(ui2.wins.cmd)
    hide_cmdline()
    options.offset = original
    local width = math.floor(vim.o.columns * options.width)
    assert(ok, err)
    assert(config.width == width and config.col == vim.o.columns - width, vim.inspect(config))
end

-- : / and ? as their icons and a space, other prompts as they are, the icon's highlight linked to Special.
function T.prompts_are_concealed_as_their_icons_followed_by_a_space()
    local icons = { [":"] = "\u{eb70}", ["/"] = "\u{eb6e}", ["?"] = "\u{eb71}" }
    for firstc, expected in pairs(icons) do
        show_cmdline(firstc, "foo")
        local line = vim.api.nvim_buf_get_lines(ui2.bufs.cmd, 0, -1, false)[1]
        local marks = vim.api.nvim_buf_get_extmarks(ui2.bufs.cmd, -1, 0, -1, { details = true })
        local conceallevel = vim.wo[ui2.wins.cmd].conceallevel
        hide_cmdline()
        local details
        for _, mark in ipairs(marks) do
            if mark[4].conceal then
                details = mark[4]
            end
        end
        assert(
            line:sub(1, 5) == firstc .. " foo"
                and conceallevel == 2
                and details
                and details.conceal == expected
                and details.end_col == 1
                and details.hl_group == "UiCmdlineIcon",
            vim.inspect({ firstc, line, marks, conceallevel })
        )
    end
    show_cmdline("=", "foo")
    local other = vim.api.nvim_buf_get_lines(ui2.bufs.cmd, 0, -1, false)[1]
    hide_cmdline()
    assert(other:find("^=foo"), other)
    local hl = vim.api.nvim_get_hl(0, { name = "UiCmdlineIcon" })
    assert(hl.link == "Special", vim.inspect(hl))
end

function T.the_new_name_prompt_is_concealed_as_its_icon()
    show_cmdline("", "foo", "New Name: ")
    local marks = vim.api.nvim_buf_get_extmarks(ui2.bufs.cmd, -1, 0, -1, { details = true })
    hide_cmdline()
    local details
    for _, mark in ipairs(marks) do
        if mark[4].conceal then
            details = mark[4]
        end
    end
    assert(
        details
            and details.conceal == "\u{f040}"
            and details.end_col == 1
            and details.hl_group == "UiCmdlineIcon",
        vim.inspect(marks)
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
        cfg.border[4][1] == " " and cfg.border[2] == "" and winhl:find("UiMsg", 1, true),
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
        -- The last line, as earlier messages can stay above it.
        local line = vim.api.nvim_buf_get_lines(ui2.bufs.msg, -2, -1, false)[1]
        assert(line == "1 line less; before #3  0 seconds ago", vim.inspect(line))
    end)
    options.hide_undo = true
    assert(ok, err)
end

return T
