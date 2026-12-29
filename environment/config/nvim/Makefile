.PHONY: look sim smoke test architecture test-filter test-file bench bench-picker bench-composer bench-check quality quality-composer quality-lifecycle quality-stream coverage lint format format-check fix-requires check ci install-deps clean pact pact-parser vex vex-parser

LUA_VERSION ?= 5.1

NVIM_BIN ?= nvim

export VUSTED_NVIM := $(NVIM_BIN)
export NVIM_LOG_FILE := /dev/null

GIT_ENV := GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always

Luacheck_CANDIDATES := luacheck $(HOME)/.luarocks/bin/luacheck
LuaCov_CANDIDATES := luacov $(HOME)/.luarocks/bin/luacov
Stylua_CANDIDATES := stylua $(HOME)/.cargo/bin/stylua

test:
	$(GIT_ENV) vusted

architecture:
	$(GIT_ENV) vusted lua/architecture

test-filter:
	$(GIT_ENV) vusted --filter="$(FILTER)"

look:
	$(GIT_ENV) vusted lua/agent_ui/sim/look_spec.lua lua/agent_ui/sim/picker_look_spec.lua lua/ui/sim

sim:
	$(GIT_ENV) SIM_SEEDS=$(or $(SEEDS),200) vusted lua/agent_ui/sim/sim_spec.lua

test-file:
	$(GIT_ENV) vusted $(FILE)

smoke:
	$(NVIM_BIN) --headless -i NONE -c 'lua require("agent_ui.health").check()' -c 'quit'
	$(GIT_ENV) vusted lua/agent_ui/permissions_spec.lua lua/agent_ui/session/hub_spec.lua lua/agent_ui/session/PermissionGate_spec.lua lua/agent_ui/picker/SessionPicker_spec.lua lua/agent_ui/sim/picker_look_spec.lua lua/agent_ui/agent_spec.lua lua/agent_ui/health_spec.lua lua/agent/acp/Server_spec.lua lua/agent/store/init_spec.lua lua/nvim_mcp/agent_tools_spec.lua

bench:
	$(NVIM_BIN) --headless -i NONE -c 'luafile bench/agent_ui.lua' -c 'cquit 1'

bench-composer:
	$(NVIM_BIN) --headless -i NONE -c 'luafile bench/composer.lua' -c 'cquit 1'

bench-picker:
	nvim --headless -c 'luafile bench/picker_preview.lua'

bench-check:
	@test -n "$(BENCH_BUDGET_MS)" || (echo "set BENCH_BUDGET_MS to a millisecond budget" && exit 1)
	BENCH_BUDGET_MS=$(BENCH_BUDGET_MS) $(NVIM_BIN) --headless -i NONE -c 'luafile bench/agent_ui.lua' -c 'cquit 1'

quality-composer: SCRIPT := composer
quality-lifecycle: SCRIPT := lifecycle
quality-stream: SCRIPT := agent_ui

quality-composer quality-lifecycle quality-stream:
	QUALITY_CHECK=1 $(NVIM_BIN) --headless -u NONE -i NONE --cmd 'set rtp^=.' -c 'luafile bench/$(SCRIPT).lua' -c 'cquit 1'

quality: test quality-composer quality-lifecycle quality-stream

coverage:
	$(GIT_ENV) vusted --coverage
	@if [ -n "$(LUA_COV)" ]; then \
		$(LUA_COV); \
	else \
		echo "luacov not installed. Run make install-deps."; \
		exit 1; \
	fi

define find_tool
$(shell for c in $(1); do if command -v $$c >/dev/null 2>&1; then echo $$c; exit; fi; done)
endef

LUA_CHECK := $(call find_tool,$(Luacheck_CANDIDATES))
LUA_COV := $(call find_tool,$(LuaCov_CANDIDATES))
STYLUA := $(call find_tool,$(Stylua_CANDIDATES))

lint:
	@if [ -n "$(LUA_CHECK)" ]; then \
		$(LUA_CHECK) . --config .luacheckrc; \
	else \
		echo "luacheck not installed. Skipping..."; \
	fi

format:
	@if [ -n "$(STYLUA)" ]; then \
		$(STYLUA) --config-path stylua.toml lua/; \
	else \
		echo "stylua not installed. Skipping..."; \
	fi

format-check:
	@if [ -n "$(STYLUA)" ]; then \
		$(STYLUA) --check --config-path stylua.toml lua/; \
	else \
		echo "stylua not installed. Skipping..."; \
	fi

fix-requires:
	nvim -l scripts/sort_requires.lua

PACT_BIN ?= ../../../engine/zig-out/bin/pact
PACT_TS_DIR := treesitter/pact
PACT_PARSER_OUT ?= $(HOME)/.local/share/nvim/site/parser/pact.so

pact:
	@for src in pact/*.pact; do \
		[ -f "$$src" ] || continue; \
		"$(PACT_BIN)" "$$src" > /dev/null; \
	done

pact-parser:
	@mkdir -p "$$(dirname "$(PACT_PARSER_OUT)")"
	cc -shared -fPIC -O2 -I "$(PACT_TS_DIR)/src" "$(PACT_TS_DIR)/src/parser.c" "$(PACT_TS_DIR)/src/scanner.c" -o "$(PACT_PARSER_OUT)"

VEX_BIN ?= ../../../engine/zig-out/bin/vex
VEX_TS_DIR := treesitter/vex
VEX_PARSER_OUT ?= $(HOME)/.local/share/nvim/site/parser/vex.so
VEX_DIST_OUT ?= dist/vex.ljbc

vex:
	@mkdir -p "$$(dirname "$(VEX_DIST_OUT)")"
	"$(VEX_BIN)" --bundle --root vex --emit ljbc -o "$(VEX_DIST_OUT)" $$(find vex -name '*.vex' | sort)

vex-parser:
	@mkdir -p "$$(dirname "$(VEX_PARSER_OUT)")"
	cc -shared -fPIC -O2 -I "$(VEX_TS_DIR)/src" "$(VEX_TS_DIR)/src/parser.c" -o "$(VEX_PARSER_OUT)"

check: lint format-check

install-deps:
	luarocks --lua-version=$(LUA_VERSION) install vusted
	luarocks --lua-version=$(LUA_VERSION) install luacheck
	luarocks --lua-version=$(LUA_VERSION) install luacov

clean:
	rm -rf luacov.stats.out luacov.report.out

ci: check quality
