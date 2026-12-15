local config = require("ui.config")

local M = {}

-- A cell of padding either side, as a border of spaces, so ui2 still sizes the window to the text.
local padding = { "", "", "", { " ", "UiMsg" }, "", "", "", { " ", "UiMsg" } }

local function style(win)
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
function M.patch(ui2)
    local messages = require("vim._core.ui2.messages")
    local set_pos = messages.set_pos
    messages.set_pos = function(...)
        set_pos(...)
        local win = ui2.wins.msg
        if vim.api.nvim_win_is_valid(win) then
            style(win)
        end
    end
    -- ui2 only widens the window, so a message replaced by a shorter one, like a spinner's, left it wide.
    local show_msg = messages.show_msg
    messages.show_msg = function(tgt, kind, content, replace_last, append, id)
        local replacing = tgt == "msg" and messages.msg.ids[id] ~= nil
        show_msg(tgt, kind, content, replace_last, append, id)
        local win = ui2.wins.msg
        if replacing and vim.api.nvim_win_is_valid(win) and messages.msg.width > 1 then
            local width = vim.api.nvim_win_call(win, function()
                local widest = 1
                for row = 1, vim.api.nvim_buf_line_count(ui2.bufs.msg) do
                    widest = math.max(widest, vim.fn.strdisplaywidth(vim.fn.getline(row)))
                end
                return math.min(widest, vim.o.columns)
            end)
            if width < messages.msg.width then
                messages.msg.width = width
                vim.api.nvim_win_resize(win, width, -1)
            end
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

return M
