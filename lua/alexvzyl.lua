-- Puts the named plugins from plugins/ and shared.nvim, which they need, on the runtimepath.
local plugins_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h") .. "/plugins"

local M = {}

-- Adds the path once, at the front, or at the end for after/ like Neovim's packages.
local function add_to_runtimepath(path, at_end)
    if vim.tbl_contains(vim.opt.runtimepath:get(), path) then
        return
    end
    if at_end then
        vim.opt.runtimepath:append(path)
    else
        vim.opt.runtimepath:prepend(path)
    end
end

function M.path(name)
    return plugins_dir .. "/" .. name .. ".nvim"
end

function M.load(names)
    for _, name in ipairs(vim.list_extend({ "shared" }, names)) do
        local path = M.path(name)
        if not vim.uv.fs_stat(path) then
            error("No plugin called " .. name, 2)
        end
        add_to_runtimepath(path)
        if vim.uv.fs_stat(path .. "/after") then
            add_to_runtimepath(path .. "/after", true)
        end
    end
end

return M
