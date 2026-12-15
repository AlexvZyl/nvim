local U = require("alex.utils.lua")

local T = {}

-- Under the directory, not a sibling that starts with its name.
function T.in_dir_is_only_inside_the_directory()
    local root, cwd = vim.fn.tempname(), vim.uv.cwd()
    for _, dir in ipairs({ "/game/sub", "/game-old" }) do
        vim.fn.mkdir(root .. dir, "p")
    end
    local inside, sibling
    vim.fn.chdir(root .. "/game/sub")
    inside = U.in_dir(root .. "/game")
    vim.fn.chdir(root .. "/game-old")
    sibling = U.in_dir(root .. "/game")
    vim.fn.chdir(cwd)
    assert(inside and not sibling, vim.inspect({ inside, sibling }))
end

return T
