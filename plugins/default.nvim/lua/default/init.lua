local M = {}

M.opts = { overrides = {} }

function M.load(opts)
    if not require("shared.plugin").supports("default.nvim", "0.10") then
        return
    end
    -- Only another colorscheme has anything to clear, which is not the case at startup.
    if vim.g.colors_name and vim.g.colors_name ~= "default" then
        vim.api.nvim_command("hi clear")
    end
    vim.g.colors_name = "default"

    M.opts = vim.tbl_deep_extend("force", M.opts, opts or {})

    vim.o.termguicolors = true

    local groups = require("default.groups")
    for group, config in pairs(groups) do
        vim.api.nvim_set_hl(0, group, config)
    end
    -- Over the group, or instead of its link, which nvim_set_hl would keep over the attributes.
    for group, config in pairs(M.opts.overrides) do
        local base = groups[group]
        local merged = base and not base.link and vim.tbl_extend("force", base, config) or config
        vim.api.nvim_set_hl(0, group, merged)
    end
end

vim.api.nvim_create_user_command("Default", function(opts)
    if opts.args == "" then
        vim.cmd.colorscheme("default")
    elseif opts.args == "palette" then
        require("default.palette").print_palette()
    else
        vim.notify("Unknown argument: " .. opts.args, vim.log.levels.ERROR)
    end
end, {
    nargs = "?",
    complete = function(_, _)
        return { "palette" }
    end,
})

return M
