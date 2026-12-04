-- BOOTSTRAP.

local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.loop.fs_stat(lazypath) then
    vim.fn.system({
        "git",
        "clone",
        "--filter=blob:none",
        "https://github.com/folke/lazy.nvim.git",
        "--branch=stable",
        lazypath,
    })
end
vim.opt.rtp:prepend(lazypath)

-- PLUGINS.

local plugins = {
    -- General UI/UX
    {
        "shortcuts/no-neck-pain.nvim",
        event = { "VeryLazy" },
        config = function()
            require("alex.plugins.no-neck-pain").setup()
        end,
    },
    {
        "lukas-reineke/indent-blankline.nvim",
        event = { "VeryLazy" },
        config = function()
            require("alex.plugins.indent-blankline")
        end,
    },
    {
        "folke/todo-comments.nvim",
        -- This needs to be at startup so that we can get the highliting.
        event = { "VeryLazy" },
        dependencies = {
            "nvim-lua/plenary.nvim",
            -- This is a dep but it does not have to be loaded with this plugin.
            -- "nvim-telescope/telescope.nvim",
        },
        config = function()
            require("alex.plugins.todo")
        end,
    },
    {
        "stevearc/oil.nvim",
        dependencies = {
            "nvim-tree/nvim-web-devicons",
        },
        config = function()
            require("alex.plugins.oil-nvim")
        end,
        lazy = false,
    },
    {
        "nvim-telescope/telescope.nvim",
        cmd = { "Telescope" },
        dependencies = {
            "nvim-lua/plenary.nvim",
            "nvim-telescope/telescope-ui-select.nvim",
            { "nvim-telescope/telescope-fzf-native.nvim", build = "make" },
            {
                "stevearc/quicker.nvim",
                config = function()
                    require("alex.plugins.quicker")
                end,
            },
        },
        config = function()
            require("alex.plugins.telescope")
        end,
    },
    {
        -- This plugin has issues when lazy.
        "lewis6991/gitsigns.nvim",
        -- event = { "VeryLazy" },
        config = function()
            require("alex.plugins.gitsigns")
        end,
        lazy = false,
    },

    -- Editing / movement.
    {
        "nvim-treesitter/nvim-treesitter-textobjects",
        lazy = false,
    },
    {
        url = "https://codeberg.org/andyg/leap.nvim",
        dependencies = "tpope/vim-repeat",
        keys = { "s", "S" },
        config = function()
            require("alex.plugins.leap")
        end,
    },

    -- Language.
    {
        "romus204/tree-sitter-manager.nvim",
        config = function()
            require("alex.plugins.tree-sitter-manager")
        end,
        branch = "develop",
    },

    -- Other.
    {
        "aserowy/tmux.nvim",
        event = { "VeryLazy" },
        config = function()
            require("tmux").setup()
        end,
    },

    -- Dependencies.
    {
        "nvim-tree/nvim-web-devicons",
        config = function()
            require("alex.plugins.nvim-web-devicons")
        end,
    },
    {
        -- Loaded by the native config.
        "neovim/nvim-lspconfig",
        lazy = true,
    },

    -- Own plugins.
    {
        -- This config, kept on the runtimepath for its after/ and spell/.
        dir = require("alexvzyl").path("alex"),
        name = "alex.nvim",
        lazy = false,
    },
    {
        dir = require("alexvzyl").path("shared"),
        name = "shared.nvim",
        lazy = true,
    },
    {
        dir = require("alexvzyl").path("lang"),
        name = "lang.nvim",
        lazy = false,
        dependencies = { "shared.nvim" },
        config = function()
            require("alex.plugins.lang")
        end,
    },
    {
        dir = require("alexvzyl").path("statusline"),
        name = "statusline.nvim",
        lazy = false,
        dependencies = { "shared.nvim" },
        config = function()
            require("alex.plugins.statusline")
        end,
    },
    {
        dir = require("alexvzyl").path("messages"),
        name = "messages.nvim",
        lazy = false,
        dependencies = { "shared.nvim" },
        config = function()
            require("alex.plugins.messages")
        end,
    },
    {
        dir = require("alexvzyl").path("winbar"),
        name = "winbar.nvim",
        lazy = false,
        dependencies = { "shared.nvim", "nvim-tree/nvim-web-devicons" },
        config = function()
            require("alex.plugins.winbar")
        end,
    },
    {
        dir = require("alexvzyl").path("review"),
        name = "review.nvim",
        cmd = { "Review", "ReviewStop", "ReviewReset" },
        keys = {
            {
                "fg",
                function()
                    require("review").files()
                end,
                desc = "Review files",
            },
        },
        dependencies = {
            "shared.nvim",
            "nvim-telescope/telescope.nvim",
            "nvim-tree/nvim-web-devicons",
        },
        config = function()
            require("alex.plugins.review")
        end,
    },

    -- Themes.
    {
        dir = require("alexvzyl").path("default"),
        name = "default.nvim",
        lazy = false,
        priority = 1000,
        config = function()
            require("alex.plugins.default")
        end,
    },
}

-- SETUP.

local opts = {
    ui = { border = "rounded", backdrop = 100 },
    defaults = { lazy = false }, -- TODO: Is this smart?
    checker = {
        notify = false,
        enabled = true,
    },
}

require("lazy").setup(plugins, opts)
