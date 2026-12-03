# default.nvim

## Setup

```lua
require("default").load({
    -- Highlight groups over the theme's, like { Comment = { italic = true } }.
    overrides = {},
})
```

## Commands

| Command | Function | Does |
|:---:|---|---|
| `:colorscheme default` | `require("default").load(opts)` | Loads the theme. |
| - | `require("default").palette()` | The theme's colours by name. |
