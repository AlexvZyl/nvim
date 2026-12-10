# shared.nvim

The config, highlight links, spinner, progress messages, test runner, benchmark timer and statistics the other plugins share.

```sh
nvim -l plugins/shared.nvim/run.lua test|bench [plugin.nvim ...]                 # logs to logs/test|bench/
nvim -l plugins/shared.nvim/bench.lua [--runs N] [--base REV] [plugin.nvim ...]  # writes data/bench/*.json
```
