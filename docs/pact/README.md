# Pact

Pact is a compiled, SVG-templated reactive UI language targeting Neovim first
(`engine/zig-out/bin/pact` → typed IR → Lua targeting `lua/ui/pact/`).

## Production Views (`environment/config/nvim/pact/`)

No generated `.lua` files are tracked in git. [loader.lua](../../environment/config/nvim/lua/ui/pact/loader.lua)
compiles `.pact` files on demand through `engine/zig-out/bin/pact` and caches the
result on disk by mtime (`stdpath('cache')/pact/`), so warm loads have 0 ms
compile cost and edits pick up automatically.

| Source | Role |
| --- | --- |
| [primitives.pact](../../environment/config/nvim/pact/primitives.pact) | Shared SVG `<defs>`, `LineRow`/`TonedRow`/`StyledSpan` models, `SectionHeader`, `KeyHint`, `IndentedRow`, `KeyValueRow` |
| [permissions_view.pact](../../environment/config/nvim/pact/permissions_view.pact) | Session permissions & rules viewer (`agent_ui/ui/PermissionsView.lua`) |
| [ask_card.pact](../../environment/config/nvim/pact/ask_card.pact) | Permission & multi-step elicitation cards (`agent_ui/transcript/status_line/ask.lua`) |
| [status_line.pact](../../environment/config/nvim/pact/status_line.pact) | Held, loading, subagent, waiting, and working transcript status lines |
| [plan_panel.pact](../../environment/config/nvim/pact/plan_panel.pact) | Floating plan progress panel (`agent_ui/transcript/model/plan_summary.lua`) |
| [transcript_winbar.pact](../../environment/config/nvim/pact/transcript_winbar.pact) | Transcript hints, sticky prompt, and live status winbar (`agent_ui/transcript/view/winbar.lua`) |
| [help_table.pact](../../environment/config/nvim/pact/help_table.pact) | Transcript keymap help table (`agent_ui/transcript/view/help.lua`) |
| [composer_bar.pact](../../environment/config/nvim/pact/composer_bar.pact) | Prompt Composer winbar & context chips (`agent_ui/composer/{header,chips}.lua`) |
| [hint_bar.pact](../../environment/config/nvim/pact/hint_bar.pact) | Shared picker footer hint bar (`surfaces/Picker.lua`, `agent_ui/picker/chrome.lua`) |
| [picker_tabs.pact](../../environment/config/nvim/pact/picker_tabs.pact) | SessionPicker header tabs (`agent_ui/picker/chrome.lua`) |
| [picker_detail.pact](../../environment/config/nvim/pact/picker_detail.pact) | SessionPicker detail pane (`agent_ui/picker/detail.lua`) |
| [picker_list.pact](../../environment/config/nvim/pact/picker_list.pact) | SessionPicker table & fuzzy-match rows (`agent_ui/picker/list.lua`) |
| [thread_panel.pact](../../environment/config/nvim/pact/thread_panel.pact) | Peer mail thread viewer (`agent_ui/picker/ThreadPanel.lua`) |
| [location_list.pact](../../environment/config/nvim/pact/location_list.pact) | Grouped location list surface (`surfaces/List.lua`) |
| [info_lens.pact](../../environment/config/nvim/pact/info_lens.pact) | Inline LSP hover & references lens (`surfaces/InfoLens.lua`) |
| [agent_feed.pact](../../environment/config/nvim/pact/agent_feed.pact) | Live streaming `AgentSession` tool feed with inline SVG status dots (`:PactSession`) |

## Commands

- Verify all production `.pact` files compile: `make -C environment/config/nvim pact`
- Rebuild Tree-sitter parser (`pact.so`): `make -C environment/config/nvim pact-parser`
- Live hot-reload preview in Neovim: `:PactPreview <path.pact>`
- Live session SVG feed in Neovim: `:PactSession [session_key]`
- Architecture & roadmap: [docs/pact.md](../pact.md), [docs/pact/roadmap.md](roadmap.md)
