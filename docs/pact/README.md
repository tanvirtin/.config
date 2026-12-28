# Pact

Pact is a compiled, SVG-templated reactive UI language targeting Neovim first
(`engine/zig-out/bin/pact` → typed IR → Lua targeting `lua/ui/pact/`).

## Production Views (`environment/config/nvim/pact/`)

Real `.pact` views compiled ahead-of-time via `make -C environment/config/nvim pact`
into `environment/config/nvim/lua/ui/pact/gen/`:

| Source | Role |
| --- | --- |
| [primitives.pact](../../environment/config/nvim/pact/primitives.pact) | Shared SVG `<defs>`, `LineRow`/`TonedRow` models, `SectionHeader`, `KeyHint`, `IndentedRow` |
| [permissions_view.pact](../../environment/config/nvim/pact/permissions_view.pact) | Session permissions & rules viewer (`agent_ui/ui/PermissionsView.lua`) |
| [ask_card.pact](../../environment/config/nvim/pact/ask_card.pact) | Permission & multi-step elicitation cards (`agent_ui/transcript/status_line/ask.lua`) |
| [location_list.pact](../../environment/config/nvim/pact/location_list.pact) | Grouped location list surface (`surfaces/List.lua`) |
| [info_lens.pact](../../environment/config/nvim/pact/info_lens.pact) | Inline LSP hover & references lens (`surfaces/InfoLens.lua`) |
| [thread_panel.pact](../../environment/config/nvim/pact/thread_panel.pact) | Peer mail thread viewer (`agent_ui/picker/ThreadPanel.lua`) |
| [agent_feed.pact](../../environment/config/nvim/pact/agent_feed.pact) | Live streaming `AgentSession` tool feed with inline SVG status dots (`:PactSession`) |

## Commands

- Compile all production views AOT: `make -C environment/config/nvim pact`
- Rebuild Tree-sitter parser (`pact.so`): `make -C environment/config/nvim pact-parser`
- Live hot-reload preview in Neovim: `:PactPreview <path.pact>`
- Live session SVG feed in Neovim: `:PactSession [session_key]`
- Architecture & roadmap: [docs/pact.md](../pact.md), [docs/pact/roadmap.md](roadmap.md)
