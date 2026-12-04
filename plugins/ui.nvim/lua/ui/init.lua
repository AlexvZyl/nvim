local config = require("ui.config")

local M = {}

local groups = {
    UiCmdlineIcon = "Special",
    UiMsg = "NormalFloat",
}

local icon_namespace = vim.api.nvim_create_namespace("ui_cmdline_icon")
local patched = false

local function cmdline_offset()
    local offset = config.options.cmdline.offset
    return type(offset) == "function" and offset() or offset
end

-- A cell of padding either side, as a border of spaces, so ui2 still sizes the window to the text.
local padding = { "", "", "", { " ", "UiMsg" }, "", "", "", { " ", "UiMsg" } }

local function style_message(win)
    local row = vim.api.nvim_win_get_config(win).row
    vim.api.nvim_win_set_config(
        win,
        { relative = "laststatus", anchor = "SW", row = row, col = 0, border = padding }
    )
    if not vim.wo[win].winhighlight:find("UiMsg", 1, true) then
        vim._with({ win = win }, function()
            vim.opt_local.winhighlight:append("Normal:UiMsg,NormalFloat:UiMsg")
        end)
    end
end

-- The message window is anchored bottom right by ui2 on every reposition, so it is moved back after.
local function patch_messages(ui2)
    local messages = require("vim._core.ui2.messages")
    local set_pos = messages.set_pos
    messages.set_pos = function(...)
        set_pos(...)
        local win = ui2.wins.msg
        if vim.api.nvim_win_is_valid(win) then
            style_message(win)
        end
    end
    local msg_show = messages.msg_show
    messages.msg_show = function(kind, ...)
        if kind == "undo" and config.options.hide_undo then
            return
        end
        return msg_show(kind, ...)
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
        vim.api.nvim_win_set_config(ui2.wins.cmd, {
            relative = "laststatus",
            anchor = "SW",
            row = 1,
            col = offset,
            width = width,
        })
    end
end

-- Newer Neovim takes the message timeout in 'messagesopt' and errors on the ui2 key, older ones only take the key.
local function message_config(timeout)
    local items = vim.tbl_filter(function(item)
        return not vim.startswith(item, "timeout:")
    end, vim.split(vim.o.messagesopt, ","))
    table.insert(items, "timeout:" .. timeout)
    if pcall(function()
        vim.o.messagesopt = table.concat(items, ",")
    end) then
        return { targets = "msg" }
    end
    return { targets = "msg", msg = { timeout = timeout } }
end

function M.setup(opts)
    config.set(opts)
    require("shared.plugin").link(groups)
    vim.o.cmdheight = 0
    local ui2 = require("vim._core.ui2")
    ui2.enable({ msg = message_config(config.options.timeout) })
    if not patched then
        patched = true
        patch_messages(ui2)
        patch_cmdline(ui2)
    end
    if config.options.winbar_separator then
        require("ui.separator").enable()
    elseif package.loaded["ui.separator"] then
        require("ui.separator").disable()
    end
end

return M
