local function github(repo)
    return "https://github.com/" .. repo
end

-- Own plugin, set up first to time the startup from here.
require("alexvzyl").load({ "pack" })
require("pack").setup({ local_dirs = { vim.fs.dirname(require("alexvzyl").path("pack")) } })

-- PLUGINS.

-- Dependencies come before the plugins that need them.
local specs = {
    github("nvim-lua/plenary.nvim"),
    github("nvim-tree/nvim-web-devicons"),
    github("tpope/vim-repeat"),
    github("shortcuts/no-neck-pain.nvim"),
    github("lukas-reineke/indent-blankline.nvim"),
    github("folke/todo-comments.nvim"),
    github("stevearc/oil.nvim"),
    github("stevearc/quicker.nvim"),
    github("nvim-telescope/telescope.nvim"),
    github("nvim-telescope/telescope-ui-select.nvim"),
    github("nvim-telescope/telescope-fzf-native.nvim"),
    github("lewis6991/gitsigns.nvim"),
    github("nvim-treesitter/nvim-treesitter-textobjects"),
    "https://codeberg.org/andyg/leap.nvim",
    { src = github("romus204/tree-sitter-manager.nvim"), version = "develop" },
    github("aserowy/tmux.nvim"),
    -- Used by the native config.
    github("neovim/nvim-lspconfig"),
}

-- Before add, which runs it on the first install too.
vim.api.nvim_create_autocmd("PackChanged", {
    callback = function(event)
        local data = event.data
        if
            data.spec.name == "telescope-fzf-native.nvim"
            and (data.kind == "install" or data.kind == "update")
        then
            vim.system({ "make" }, { cwd = data.path }):wait()
        end
    end,
})

vim.pack.add(specs, { load = true, confirm = false })

-- Own plugins, which are not managed.
require("alexvzyl").load({
    "alex",
    "default",
    "lang",
    "statusline",
    "messages",
    "winbar",
    "review",
})

-- SETUP.

local function config(name)
    return function()
        require("alex.plugins." .. name)
    end
end

-- Straight away, the theme first.
for _, setup in ipairs({
    config("default"),
    config("nvim-web-devicons"),
    config("oil-nvim"),
    config("gitsigns"),
    config("leap"),
    config("tree-sitter-manager"),
    config("lang"),
    config("statusline"),
    config("messages"),
    config("winbar"),
    config("review"),
}) do
    setup()
end

-- Once Neovim started, as they are not needed to show the first screen.
local deferred = {
    function()
        require("alex.plugins.no-neck-pain").setup()
    end,
    config("indent-blankline"),
    config("todo"),
    function()
        require("tmux").setup()
    end,
    config("quicker"),
    config("telescope"),
}

vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
        vim.schedule(function()
            for _, setup in ipairs(deferred) do
                setup()
            end
        end)
    end,
})
