# AGENTS.md

Neovim config and plugins. Each plugin lives in `plugins/`, the config itself in `plugins/alex.nvim`, and `lua/alexvzyl.lua` loads them. Open work is in `docs/TODO.md`.

## Tests

From a plugin's directory:

    nvim --clean --headless -c "luafile tests/run.lua"     # FILTER=text runs only matching tests
    nvim --clean --headless -c "luafile tests/bench.lua"   # benchmarks

For a bug, write the failing test first, see it fail, then fix it.

## Style

- Format with stylua (`.stylua.toml`).
- Self-describing names.
- Short, plain comments; one-line module headers.
- Minimal plugin READMEs, in this order:
  - `# name.nvim`, then one line on what it does.
  - `## Setup`: the `setup` call with every option at its default, with short comments.
  - `## Commands`: one table of the public API, `| Command | Function | Does |`, a row per command and function, `-` where there is none.
- Benchmarks as % diff against main, negative is faster.

## Git

- Never push.
- No Co-Authored-By trailers.
- Commit subjects at most 50 characters.
- Add a commit description to give context when it makes sense.
