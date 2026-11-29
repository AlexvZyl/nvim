# "${HOME}/.config/nvim"

[![plugins](https://github.com/AlexvZyl/nvim/actions/workflows/plugins.yml/badge.svg)](https://github.com/AlexvZyl/nvim/actions/workflows/plugins.yml)

<img width="2559" height="1439" alt="image" src="https://github.com/user-attachments/assets/9df1727d-fbc1-4987-93db-0f0e8f55c228" />

Configuration files and custom modules for Neovim.

I do not use a distro becuase:
1. They are fragile.
2. I like doing things myself.

## Some notes

- I am on an endeavour to reduce the surface of `plugins/alex.nvim/lua/alex/plugins` as much as possible, and replace it with custom stuff in `plugins/alex.nvim/lua/alex/native` (within reason, of course).
- I am not setting up my packages in the way that is described by `lazy.nvim`.  I am trying to keep my configs "package manager agnostic" as far as possible.
- I try to keep all of the key bindings in [one file](https://github.com/AlexvZyl/nvim/blob/main/plugins/alex.nvim/lua/alex/keymaps.lua) so that it is easier to keep track of everything and prevent conflicts.
- You can add more LSPs to the end of [this file](https://github.com/AlexvZyl/nvim/blob/main/plugins/alex.nvim/lua/alex/native/lsp.lua).

## Plugins

I keep my own plugins in [plugins](plugins), my config being one of them.

| Plugin | Description |
|---|---|
| [alex.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/alex.nvim) | My config. |
| [default.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/default.nvim) | The default Neovim theme, slightly improved. |
| [lang.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/lang.nvim) | Diagnostics, formatting, completion and treesitter for the built-in LSP client. |
| [review.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/review.nvim) | Review a branch against a base ref, in place. |
| [statusline.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/statusline.nvim) | A minimal global statusline. |
| [winbar.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/winbar.nvim) | A winbar with the file's icon and name. |

## Installing

My config:

```sh
git clone https://github.com/AlexvZyl/nvim ~/.config/nvim
```

Only the plugins, with lazy. Keep the ones you want (shared.nvim is added for you):

```lua
{
    "AlexvZyl/nvim",
    priority = 1000, -- Only strictly required for default.nvim because it is a theme.
    cmd = "Review", -- If you only install review.nvim, you can lazyload it like this.
    lazy = false, -- Otherwise, you probably need this.
    dependencies = { "nvim-tree/nvim-web-devicons", "nvim-telescope/telescope.nvim" },
    config = function()
        require("alexvzyl").load({ "default", "lang", "review", "statusline", "winbar" })
        require("default").load()
        require("lang").setup()
        require("review").setup()
        require("statusline").setup()
        require("winbar").setup()
    end,
},
```

---

*Built with a lot of help from Claude, but not vibe coded: I design and review the code, and everything is tested and benchmarked. Written in-house to keep external plugins, and their security risk, to a minimum.*
