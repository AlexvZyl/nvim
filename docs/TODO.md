# TODO

## review.nvim

- [ ] Review against a commit SHA, not only a ref.
- [ ] Re-review `Buffer`.
- [ ] Add `---@field` lists to `Buffer` and `ChangedFile`.
- [ ] Find what holds the extra ~0.5 MB of Lua memory compared with before the redesign.

## Benchmarks

- [ ] Alternate the two sides run by run instead of reusing cached results.
- [ ] Report time waiting for git separately.

## Repo

- [x] Add an AGENTS.md in the root, without a CLAUDE.md.
- [ ] Add a disclaimer to the plugins.
- [ ] Find a better way to load the plugins from the config.
- [ ] Move the language configuration into a plugin.
