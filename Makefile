# Every plugin, or one with PLUGIN=name. FILTER=text runs only matching tests or benchmarks.
PLUGINS := $(if $(PLUGIN),plugins/$(PLUGIN).nvim,$(wildcard plugins/*.nvim))
LUALS_LOG := $(or $(TMPDIR),/tmp)/nvim-luals

SHELL := bash

.PHONY: lint format test bench

lint:
	stylua --check $(PLUGINS)
	@status=0; for plugin in $(PLUGINS); do \
		report=$$(lua-language-server --check "$$plugin" --checklevel=Warning --logpath=$(LUALS_LOG)); \
		echo "$$report" | grep -q "no problems" || { echo "$$report"; status=1; }; \
	done; exit $$status

format:
	stylua $(PLUGINS)

# All at once, JOBS processes at a time, by default as many as there are cores, or performance cores for benchmarks.
# Logs go to logs/test and logs/bench.
test:
	@nvim -l plugins/shared.nvim/run.lua test $(PLUGINS)

bench:
	@nvim -l plugins/shared.nvim/run.lua bench $(PLUGINS)
