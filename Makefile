# Every plugin, or one with PLUGIN=name. FILTER=text runs only matching tests or benchmarks.
PLUGINS := $(if $(PLUGIN),plugins/$(PLUGIN).nvim,$(wildcard plugins/*.nvim))
LUALS_LOG := $(or $(TMPDIR),/tmp)/nvim-luals

# Runs tests/$(1).lua of each plugin with it, all of them even once one fails.
define run_each
	@status=0; for script in $(wildcard $(addsuffix /tests/$(1).lua,$(PLUGINS))); do \
		plugin=$$(dirname "$$(dirname "$$script")"); \
		echo "== $$(basename "$$plugin")"; \
		(cd "$$plugin" && nvim --clean --headless -c "luafile tests/$(1).lua") || status=1; \
	done; exit $$status
endef

.PHONY: lint format test bench

lint:
	stylua --check $(PLUGINS)
	@status=0; for plugin in $(PLUGINS); do \
		report=$$(lua-language-server --check "$$plugin" --checklevel=Warning --logpath=$(LUALS_LOG)); \
		echo "$$report" | grep -q "no problems" || { echo "$$report"; status=1; }; \
	done; exit $$status

format:
	stylua $(PLUGINS)

test:
	$(call run_each,run)

bench:
	$(call run_each,bench)
