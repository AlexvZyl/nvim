local config = require("ui.config")

local M = {}

local groups = {
    UiCmdlineIcon = "Special",
    UiMsg = "NormalFloat",
}

local icon_namespace = vim.api.nvim_create_namespace("ui_cmdline_icon")
local patched = false
local filler = { buf = -1, win = -1 }

local function cmdline_offset()
    local offset = config.options.cmdline.offset
    return type(offset) == "function" and offset() or offset
end

local function style_message(win)
    local row = vim.api.nvim_win_get_config(win).row
    vim.api.nvim_win_set_config(win, { relative = "laststatus", anchor = "SW", row = row, col = 0, border = "none" })
    if not vim.wo[win].winhighlight:find("UiMsg", 1, true) then
        vim._with({ win = win }, function()
            vim.opt_local.winhighlight:append("Normal:UiMsg,NormalFloat:UiMsg")
        end)
    end
end

-- The message window is anchored bottom right by ui2 on every reposition, so it is moved back after.
local function patch_message_position(ui2)
    local messages = require("vim._core.ui2.messages")
    local set_pos = messages.set_pos
    messages.set_pos = function(...)
        set_pos(...)
        local win = ui2.wins.msg
        if vim.api.nvim_win_is_valid(win) then
            style_message(win)
        end
    end
end

-- Windows have no padding on the right, so the columns are a window of their own, beside the cmdline.
local function show_filler(ui2, columns)
    local cmd = ui2.wins.cmd
    local cmd_config = vim.api.nvim_win_get_config(cmd)
    local filler_config = {
        relative = "laststatus",
        anchor = "SW",
        row = 1,
        col = cmd_config.col + cmd_config.width,
        width = columns,
        height = vim.api.nvim_win_get_height(cmd),
        hide = false,
    }
    if not vim.api.nvim_win_is_valid(filler.win) then
        if not vim.api.nvim_buf_is_valid(filler.buf) then
            filler.buf = vim.api.nvim_create_buf(false, true)
        end
        filler.win = vim.api.nvim_open_win(
            filler.buf,
            false,
            vim.tbl_extend("force", filler_config, {
                style = "minimal",
                border = "none",
                focusable = false,
                noautocmd = true,
                zindex = cmd_config.zindex,
            })
        )
        vim.wo[filler.win].winhighlight = "Normal:MsgArea"
    else
        vim.api.nvim_win_set_config(filler.win, filler_config)
    end
end

local function hide_filler()
    if vim.api.nvim_win_is_valid(filler.win) then
        vim.api.nvim_win_set_config(filler.win, { hide = true })
    end
end

-- ui2 raises 'cmdheight' while a command is typed, pushing the statusline up, so the cmdline is drawn over it. The
-- ':' is concealed and not replaced, as ui2 highlights the line as Vimscript by it, and the space after it is text, as
-- the cursor would sit before a virtual one when the line is empty.
local function patch_cmdline(ui2)
    local cmdline = require("vim._core.ui2.cmdline")
    local cmdline_show = cmdline.cmdline_show
    cmdline.cmdline_show = function(content, pos, firstc, ...)
        local options = config.options.cmdline
        local icon = options.icons and options.icons[firstc]
        cmdline_show(content, pos, icon and (firstc .. " ") or firstc, ...)
        vim.api.nvim_buf_clear_namespace(ui2.bufs.cmd, icon_namespace, 0, -1)
        if icon then
            vim.api.nvim_buf_set_extmark(ui2.bufs.cmd, icon_namespace, cmdline.srow, 0, {
                end_col = 1,
                conceal = icon,
                hl_group = "UiCmdlineIcon",
            })
        end
        vim._with({ noautocmd = true, o = { splitkeep = "screen" } }, function()
            vim.o.cmdheight = 0
        end)
        local offset = cmdline_offset()
        local width = options.width > 1 and options.width or vim.o.columns * options.width
        width = math.min(math.floor(width), vim.o.columns - offset)
        local right = math.min(options.padding.right, width)
        vim.api.nvim_win_set_config(ui2.wins.cmd, {
            relative = "laststatus",
            anchor = "SW",
            row = 1,
            col = offset,
            width = width - right,
        })
        if right > 0 then
            show_filler(ui2, right)
        else
            hide_filler()
        end
    end
    local cmdline_hide = cmdline.cmdline_hide
    cmdline.cmdline_hide = function(...)
        cmdline_hide(...)
        hide_filler()
    end
end

function M.setup(opts)
    config.set(opts)
    require("shared.plugin").link(groups)
    vim.o.cmdheight = 0
    local ui2 = require("vim._core.ui2")
    ui2.enable({ msg = { targets = "msg", msg = { timeout = config.options.timeout } } })
    if not patched then
        patched = true
        patch_message_position(ui2)
        patch_cmdline(ui2)
    end
    if config.options.winbar_separator then
        require("ui.separator").enable()
    elseif package.loaded["ui.separator"] then
        require("ui.separator").disable()
    end
end

return M
