# Repository Guide

This repository is the `tin` environment control plane and Neovim native agent workspace (`~/.tin`).

## Layout

- `bootstrap.sh` — one-command workstation bootstrap (`git clone ... ~/.tin && ~/.tin/bootstrap.sh`; pass `--with-native` to install optional local `llama-cpp` + Qwen4 + LaunchAgent).
- `install.sh` — installs the `tin` CLI and runtime files only (no workstation side effects).
- `engine/` — Zig 0.17 `tin` CLI (`link`, `fonts`, `recipe`, `install`, `artifact`, `validate`, `heal`).
- `editor/` — Vex sources, Neovim bindings and views. Build with `make -C environment/config/nvim vex`.
- `environment/config/nvim/` — Neovim config, `lua/agent/` native LLM runtime + ACP server, `lua/agent_ui/` multi-agent UI & orchestration, `lua/nvim_mcp/` editor MCP tools, `lua/architecture/` static architectural checks.
- `environment/recipes/` — declarative tool installers (`neovim`, `libgit2`, `libghostty-vt`, `antigravity-cli`, `llama-cpp`, `zsh`, `starship`, `git`, `gh`, `ripgrep`).
- `environment/bin/llama-local` — raw-file-first loopback `llama-server` launcher and model manager (`fetch`, `import`, `list`, `verify`, offline `-m` launch from `~/models/*.gguf` with `.sha256` sidecars, `--alias`, `--fit on`, `--flash-attn on`, `q8_0` KV cache, Qwen sampling defaults, auto-sized context: 128K on 48 GB+ Macs, 64K on 24 GB+, 16K below).
- `environment/config/tin/skills/` — tracked `tin` skill definitions (`tin-engineering`, `zig`), exported to `~/.agents/skills/` for Antigravity.

## Active Agent Setup

- **Cloud lead (default):** `antigravity` (`agy acp`, built into `environment/config/nvim/lua/agent_ui/agents/builtins.lua`). Sign in with `agy login`.
- **Local worker (default subagent):** `native`, configured zero-config for local `llama-cpp` at `http://127.0.0.1:8080/v1` (`cache_prompt = true`, selects a model when ACP opens a session and prefers a loaded model from `/v1/models` during automatic discovery, serialized through local GPU admission pools).
- **Cloud-to-local delegation tools:**
  - `agent_list({ probe = true })` — inspect configured agents, capabilities, and live local server models.
  - `session_new({ prompt, read_only, tools, thinking, output_schema, wait = true })` — launch bounded local workers (monotonic capability narrowing on descendants).
  - `session_map({ items, prompt, read_only, thinking, output_schema, wait = true, close = true })` — fan out structured checks across files/items serially through the local GPU pool and auto-close workers.
- **Health check:** Run `:checkhealth agent_ui` in Neovim to check `llama-server`, local `native` reachability/models, and external ACP binaries.

## Verification Commands

- Lua lint + format: `make -C environment/config/nvim check`
- Lua architecture suite: `make -C environment/config/nvim architecture`
- Lua targeted tests: `make -C environment/config/nvim test-file FILE="lua/agent_ui/agents/init_spec.lua"`
- Lua full test suite: `make -C environment/config/nvim test`
- Zig tests + architecture checks: `cd engine && zig build test && zig build architecture`
- Recipe validation: `tin validate recipe environment/recipes/<name>.yml`

## Engineering & Commit Rules

- Lua functions return at most two values. The second slot is reserved for an
  error. Group multiple outputs into one table with descriptive fields. Apply
  this to helpers, tests, benchmarks and scripts too. See `environment/config/AGENTS.md`.

- Follow `environment/config/AGENTS.md` and the `tin-engineering` / `zig` skills:
  - No explanatory prose comments in Lua; only annotations (`---@`) and directives.
  - Action-verb function names, no free-standing module/class helpers, define-before-call, shortest-first requires in `agent_ui/`.
  - Keep `tinrc.yml` at repo root neutral (no personal identity or `install:`/`recipes:` — enforced by `engine/src/tin/commands/init.zig`).
  - Never add AI co-author trailers (`Co-Authored-By:`) or "Generated with" footers to commits or PRs.
