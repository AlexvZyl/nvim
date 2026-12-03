# shared.nvim

What the other plugins share: config, highlight links, the test runner, the benchmark timer and statistics.

```sh
nvim -l plugins/shared.nvim/run.lua test|bench [plugin.nvim ...]                 # logs to logs/test|bench/
nvim -l plugins/shared.nvim/bench.lua [--runs N] [--base REV] [plugin.nvim ...]  # writes data/bench/*.json
```
