local T = {}

local function hl(name)
    return vim.api.nvim_get_hl(0, { name = name, link = false })
end

function T.colorscheme_loads_the_theme()
    vim.cmd.colorscheme("default")
    assert(vim.g.colors_name == "default", vim.g.colors_name)
    assert(hl("Comment").italic, vim.inspect(hl("Comment")))
end

-- Over a linked group, the override replaces the link.
function T.overrides_apply_over_linked_groups()
    require("default").load({ overrides = { Boolean = { fg = "#ff0000" } } })
    local boolean = hl("Boolean")
    require("default").opts.overrides = {}
    assert(boolean.fg == 0xff0000, vim.inspect(boolean))
end

return T
