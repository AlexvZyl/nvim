# AGENTS.md

Neovim config and plugins. Each plugin lives in `plugins/`, the config itself in `plugins/alex.nvim`, and `lua/alexvzyl.lua` loads them. Open work is in `docs/TODO.md`.

## Tests

From a plugin's directory:

    nvim --clean --headless -c "luafile tests/run.lua"     # FILTER=text runs only matching tests
    nvim --clean --headless -c "luafile tests/bench.lua"   # benchmarks

Or from the root: `make lint`, `make format`, `make test`, `make bench`, with `PLUGIN=name` for one plugin. `make test`
and `make bench` run every plugin at once, `JOBS=n` processes at a time. Tests print only failures and a summary,
and logs go to `logs/test/` and `logs/bench/`.

For a bug, write the failing test first, see it fail, then fix it.

## Long sessions

When asked to work on a plugin until the session runs out, loop through these in order, going back to 1 after each
change:

1. Break it. For each break: failing test, see it fail, fix, see it pass.
2. Make it shorter and more readable: fewer lines, Lua classes (`Name.__index = Name`) instead of module-level state.
   The tests stay green and unchanged, as they cover the UX.
3. Consolidate the tests: merge or drop tests that check the same thing, so each behaviour is tested once.
4. Add benchmarks for what has none.
5. Optimise against them, reporting each as % diff against main.

Commit each step on its own, with related changes together, like the fixes to one area in a pass. Fix what you
find. Only add to `docs/TODO.md` what has no simple fix, like what needs a decision or a larger change.

## Style

- Prefer fewer lines, simplicity and performance, and classes (metatables, `Name.__index = Name`) where they fit.
- Format with stylua (`.stylua.toml`).
- Plugin highlight groups only link to other groups, with `default = true` so colorschemes override them. Looks I
  ask for, like a colour or italic, go in default.nvim, the colorscheme.
- Self-describing names.
- Short, plain comments, at most two lines, saying what and why; never list fields or arguments. One-line module
  headers.
- Minimal plugin READMEs, in this order:
  - `# name.nvim`, then one line on what it does.
  - `## Setup`: the `setup` call with every option at its default, with short comments.
  - `## Commands`: one table of the public API, `| Command | Function | Does |`, a row per command and function, `-` where there is none.
- Benchmarks as % diff against main, negative is faster.
- Size options (widths, heights) take cells when 1 or more, or below 1 a ratio of what they sit in, recomputed on
  resize.
- Each plugin's setup starts with `require("shared.plugin").supports(name, version)`, which warns once and stops it
  on an older Neovim. Keep the version the oldest the plugin runs on: when using an API newer than it, raise it,
  checking `:h news` for when it came.
- Nerd Font icons are private-use characters that often show as blank or a space, so rewriting a line drops them.
  Write new ones as `\u{...}` escapes, and before committing check the diff removes none by accident, e.g. count
  the characters in U+E000-U+F8FF and U+F0000-U+FFFFD on removed and added lines.

## Git

- Never push.
- No Co-Authored-By trailers.
- Commit subjects at most 50 characters.
- Add a commit description when the subject doesn't make clear what happened or why. Keep it as short as possible without losing information.
