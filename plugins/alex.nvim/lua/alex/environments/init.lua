local M = {}

M.should_setup = true

function M.init()
    -- Editor specific configs.
    if vim.g.vscode then
        require("alex.environments.vscode")
        M.should_setup = false
        return
    end

    -- Setup environment variables.
    local env_file = os.getenv("HOME") .. "/.private/nvim_env.lua"
    if vim.uv.fs_stat(env_file) then
        vim.cmd("luafile " .. env_file)
    end

    -- This makes neovim load faster.
    vim.loader.enable()

    if vim.g.neovide then
        require("alex.environments.neovide")
        return
    end

    -- TODO: Check if we are in wezterm specifically.
    require("alex.environments.wezterm")
end

M.init()

return M
