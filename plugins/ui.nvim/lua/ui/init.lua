local config = require("ui.config")

local M = {}

local groups = {
    UiCmdlineIcon = "Special",
    UiMsg = "NormalFloat",
}

local patched = false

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
        require("ui.messages").patch(ui2)
        require("ui.cmdline").patch(ui2)
    end
    if config.options.hide_undo then
        vim.opt.shortmess:append("u")
    else
        vim.opt.shortmess:remove("u")
    end
    if config.options.winbar_separator then
        require("ui.separator").enable()
    elseif package.loaded["ui.separator"] then
        require("ui.separator").disable()
    end
end

return M
