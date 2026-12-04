# "${HOME}/.config/nvim"

[![plugins](https://github.com/AlexvZyl/nvim/actions/workflows/plugins.yml/badge.svg)](https://github.com/AlexvZyl/nvim/actions/workflows/plugins.yml)

<img width="2559" height="1439" alt="image" src="https://github.com/user-attachments/assets/9df1727d-fbc1-4987-93db-0f0e8f55c228" />

---

This repository started as my personal neovim config.  I ended up hand-rolling some stuff and this is now essentially a collection of plugins, one of which is my personal config.  Install what you wish.

## Some notes

- I am not setting up my packages in the way that is described by `lazy.nvim`.  I am trying to keep my configs "package manager agnostic" as far as possible.
- I try to keep all of the key bindings in [one file](https://github.com/AlexvZyl/nvim/blob/main/plugins/alex.nvim/lua/alex/keymaps.lua) so that it is easier to keep track of everything and prevent conflicts.
- Refer to [this file](https://github.com/AlexvZyl/nvim/blob/main/plugins/alex.nvim/lua/alex/native/lsp.lua) for setting up LSPs.

## Plugins

I keep my own plugins in [plugins](plugins), my config being one of them.

| Plugin | Description |
|---|---|
| [alex.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/alex.nvim) | My personal config. |
| [default.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/default.nvim) | The default Neovim theme, slightly improved. |
| [lang.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/lang.nvim) | Diagnostics, formatting, completion and treesitter for the built-in LSP client. |
| [pack.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/pack.nvim) | Startup time, plugins and updates for `vim.pack`. |
| [review.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/review.nvim) | Review a branch against a base ref, in place. |
| [statusline.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/statusline.nvim) | A minimal global statusline. |
| [ui.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/ui.nvim) | Minor tweaks and improvements to Neovim's UI. |
| [winbar.nvim](https://github.com/AlexvZyl/nvim/tree/main/plugins/winbar.nvim) | A minimal local winbar. |

## Installing

My config:

```sh
git clone https://github.com/AlexvZyl/nvim ~/.config/nvim
```

Only the plugins (keep the ones you want; `shared.nvim` is added for you):

<details>
<summary>vim.pack (Neovim 0.12+)</summary>

```lua
vim.pack.add({
    "https://github.com/nvim-tree/nvim-web-devicons",
    "https://github.com/nvim-telescope/telescope.nvim",
    "https://github.com/AlexvZyl/nvim",
})

require("alexvzyl").load({ "default", "lang", "pack", "review", "statusline", "ui", "winbar" })
require("default").load()
require("lang").setup()
require("pack").setup()
require("review").setup()
require("statusline").setup()
require("ui").setup()
require("winbar").setup()
```

</details>

<details>
<summary>pack.nvim</summary>

```lua
vim.pack.add({ "https://github.com/AlexvZyl/nvim" })
local alexvzyl = require("alexvzyl")
alexvzyl.load({ "pack" })

local pack = require("pack")
pack.setup({ local_dirs = { vim.fs.dirname(alexvzyl.path("pack")) } })

pack.add_remote({
    "nvim-tree/nvim-web-devicons",
})

pack.defer_remote({
    "nvim-telescope/telescope.nvim",
})

pack.add_local({
    { "default", config = function() require("default").load() end },
    { "lang", config = function() require("lang").setup() end },
    { "statusline", config = function() require("statusline").setup() end },
    { "ui", config = function() require("ui").setup() end },
    { "winbar", config = function() require("winbar").setup() end },
})

pack.defer_local({
    { "review", config = function() require("review").setup() end },
})
```

</details>

<details>
<summary>lazy.nvim</summary>

```lua
{
    "AlexvZyl/nvim",
    priority = 1000, -- Only strictly required for default.nvim because it is a theme.
    cmd = "Review", -- If you only install review.nvim, you can lazyload it like this.
    lazy = false, -- Otherwise, you probably need this.
    dependencies = { "nvim-tree/nvim-web-devicons", "nvim-telescope/telescope.nvim" },
    config = function()
        require("alexvzyl").load({ "default", "lang", "pack", "review", "statusline", "ui", "winbar" })
        require("default").load()
        require("lang").setup()
        require("pack").setup()
        require("review").setup()
        require("statusline").setup()
        require("ui").setup()
        require("winbar").setup()
    end,
},
```

</details>

---

*Built with a lot of help from Claude, but not vibe coded: I design and review the code, and everything is tested and benchmarked. Written in-house to keep external plugins, and their security risk, to a minimum.*
