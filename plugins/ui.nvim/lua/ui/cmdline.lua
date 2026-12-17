local config = require("ui.config")

local M = {}

local icon_namespace = vim.api.nvim_create_namespace("ui_cmdline_icon")

local function column(width)
    local offset = config.options.cmdline.offset
    if offset == nil then
        return math.floor((vim.o.columns - width) / 2)
    end
    return type(offset) == "function" and offset() or offset
end

local function width_for(options)
    local width = options.width >= 1 and options.width or vim.o.columns * options.width
    return math.floor(math.min(width, vim.o.columns))
end

-- Drawn over the statusline. The ':' is concealed, not replaced, as ui2 highlights the line as Vimscript by it, and
-- the space after it is text, as the cursor would sit before a virtual one when the line is empty.
function M.patch(ui2)
    local cmdline = require("vim._core.ui2.cmdline")
    local cmdline_show = cmdline.cmdline_show
    cmdline.cmdline_show = function(content, pos, firstc, prompt, indent, level, hl_id)
        local options = config.options.cmdline
        local icon = options.icons and options.icons[firstc]
        local prompt_text = prompt:match("^(.-)%s*$")
        local prompt_icon = options.prompts and options.prompts[prompt_text]
        local prompt_padding
        if prompt_icon then
            prompt_icon, prompt_padding = prompt_icon:match("^(.-)(%s*)$")
            prompt, hl_id = " " .. prompt_padding, 0
        end
        cmdline_show(content, pos, icon and (firstc .. " ") or firstc, prompt, indent, level, hl_id)
        vim.api.nvim_buf_clear_namespace(ui2.bufs.cmd, icon_namespace, 0, -1)
        if icon then
            vim.api.nvim_buf_set_extmark(ui2.bufs.cmd, icon_namespace, cmdline.srow, 0, {
                end_col = 1,
                conceal = icon,
                hl_group = "UiCmdlineIcon",
            })
        elseif prompt_icon then
            vim.api.nvim_buf_set_extmark(ui2.bufs.cmd, icon_namespace, cmdline.srow, 0, {
                end_col = 1,
                conceal = prompt_icon,
                hl_group = "UiCmdlineIcon",
            })
        end
        local width = width_for(options)
        local col = column(width)
        -- Ending at the right edge when the offset leaves no room, as in a narrow terminal.
        if col >= vim.o.columns then
            col = vim.o.columns - width
        end
        vim.api.nvim_win_set_config(ui2.wins.cmd, {
            relative = "laststatus",
            anchor = "SW",
            row = 1,
            col = col,
            width = math.min(width, vim.o.columns - col),
        })
    end
end

return M
