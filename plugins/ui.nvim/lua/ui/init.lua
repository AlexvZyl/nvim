local config = require("ui.config")

local M = {}

local groups = {
    UiCmdlineIcon = "Special",
    UiMsg = "NormalFloat",
}

local patched = false

function M.setup(opts)
    if not require("shared.plugin").supports("ui.nvim", "0.13") then
        return
    end
    config.set(opts)
    require("shared.plugin").link(groups)
    vim.o.cmdheight = 0
    local ui2 = require("vim._core.ui2")
    -- Replaces any timeout already there.
    vim.opt.messagesopt:append("timeout:" .. config.options.timeout)
    ui2.enable({ msg = { targets = "msg" } })
    if not patched then
        patched = true
        require("ui.messages").patch(ui2)
        require("ui.cmdline").patch(ui2)
    end
    if config.options.hide_undo then
        vim.opt.shortmess:append("u")
    else
        vim.opt.shortmess:remove("u")
    end
    require("ui.float_return")[config.options.float_return and "enable" or "disable"]()
    if config.options.winbar_separator then
        require("ui.separator").enable()
    elseif package.loaded["ui.separator"] then
        require("ui.separator").disable()
    end
end

return M
