# Every plugin, or one with PLUGIN=name. FILTER=text runs only matching tests or benchmarks.
PLUGINS := $(if $(PLUGIN),plugins/$(PLUGIN).nvim,$(wildcard plugins/*.nvim))
LUALS_LOG := $(or $(TMPDIR),/tmp)/nvim-luals

SHELL := bash

# Runs tests/$(1).lua of each plugin with it, all of them even once one fails, then sums them up.
define run_each
	@status=0; summary=""; log=$$(mktemp); \
	for script in $(wildcard $(addsuffix /tests/$(1).lua,$(PLUGINS))); do \
		plugin=$$(dirname "$$(dirname "$$script")"); name=$$(basename "$$plugin"); \
		echo "== $$name"; \
		(cd "$$plugin" && nvim --clean --headless -c "luafile tests/$(1).lua") 2>&1 | tee "$$log"; \
		code=$${PIPESTATUS[0]}; [ "$$code" = 0 ] || status=1; \
		counts=$$(grep -E "^[0-9]+ passed, [0-9]+ failed" "$$log" | tail -1); \
		summary+=$$(printf "\n%-18s %s" "$$name" "$${counts:-$$([ "$$code" = 0 ] && echo ok || echo failed)}"); \
	done; rm -f "$$log"; \
	echo; echo "== summary$$summary"; exit $$status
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
