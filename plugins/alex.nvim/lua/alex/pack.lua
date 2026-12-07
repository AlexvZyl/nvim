local alexvzyl = require("alexvzyl")
alexvzyl.load({ "pack" })

local pack = require("pack")
pack.setup({
    -- Only headless updates, after a review, so none happen by accident.
    disable_updates = function()
        return #vim.api.nvim_list_uis() > 0
    end,
    local_dirs = { vim.fs.dirname(alexvzyl.path("pack")) },
})

local function config(name)
    return function()
        local mod = require("alex.plugins." .. name)
        if type(mod) == "table" and type(mod.setup) == "function" then
            mod.setup()
        end
    end
end

pack.add_local({
    "alex",
    "shared",
    "pack",
    { "default", config = config("default") },
    { "lang", config = config("lang") },
    { "statusline", config = config("statusline") },
    { "ui", config = config("ui") },
    { "winbar", config = config("winbar") },
})

pack.defer_local({
    { "review", config = config("review") },
})

pack.add_remote({
    { "nvim-tree/nvim-web-devicons", config = config("nvim-web-devicons") },
    { "neovim/nvim-lspconfig", dep = true },
})

-- Eager only for a directory like `nvim .`, which it opens.
local opens_directory = vim.fn.argc() > 0 and vim.fn.isdirectory(vim.fn.argv(0)) == 1
local add_oil = opens_directory and pack.add_remote or pack.defer_remote
add_oil({ { "stevearc/oil.nvim", config = config("oil-nvim") } })

pack.defer_remote({
    { "lewis6991/gitsigns.nvim", config = config("gitsigns") },
    { "nvim-treesitter/nvim-treesitter-textobjects", config = config("treesitter-textobjects") },
    -- { "shortcuts/no-neck-pain.nvim", config = config("no-neck-pain") },
    { "lukas-reineke/indent-blankline.nvim", config = config("indent-blankline") },
    -- {
    --     "folke/todo-comments.nvim",
    --     config = config("todo"),
    --     deps = { "nvim-lua/plenary.nvim" },
    -- },
    -- { "stevearc/quicker.nvim", config = config("quicker") },
    {
        "nvim-telescope/telescope.nvim",
        config = config("telescope"),
        deps = {
            "nvim-lua/plenary.nvim",
            "nvim-telescope/telescope-ui-select.nvim",
            { "nvim-telescope/telescope-fzf-native.nvim", build = "make" },
        },
    },
    -- {
    --     "https://codeberg.org/andyg/leap.nvim",
    --     config = config("leap"),
    --     deps = { "tpope/vim-repeat" },
    -- },
    -- {
    --     "romus204/tree-sitter-manager.nvim",
    --     version = "develop",
    --     config = config("tree-sitter-manager"),
    -- },
    { "aserowy/tmux.nvim", config = config("tmux") },
})
