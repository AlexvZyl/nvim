# shared.nvim

The config, highlight links, spinner, progress messages, test runner, benchmark timer and statistics the other plugins share.

## Setup

```lua
require("shared").setup({
    -- For spinners that do not pick their own: frames, four dots round the cell, and milliseconds per frame.
    spinner = { frames = { "⠹", "⢸", "⣰", "⣤", "⣆", "⡇", "⠏", "⠛" }, rate = 120 },
})
```

```sh
nvim -l plugins/shared.nvim/run.lua test|bench [plugin.nvim ...]                 # logs to logs/test|bench/
nvim -l plugins/shared.nvim/bench.lua [--runs N] [--base REV] [plugin.nvim ...]  # writes data/bench/*.json
```
