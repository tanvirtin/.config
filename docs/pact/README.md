# Pact workspace

Pact is a compiled, SVG-templated reactive UI language targeting Neovim first
(`engine/zig-out/bin/pact` → typed IR → Lua targeting `lua/ui/pact/`).

## Executable examples (all 16 files compiled & verified)

Every `.pact` file in `docs/pact/` uses the real SVG + `model` + `port` grammar
and compiles cleanly with `engine/zig-out/bin/pact` (`--emit lua` and `--emit ir`):

| Example | What it proves |
| --- | --- |
| [tools.pact](tools.pact) | Typed `model` schemas, keyed `for` loops, generated `<buffer>`, SVG `<g>`/`<text>` layout |
| [svg_panel.pact](svg_panel.pact) | Reusable `<defs>` (`#card`, `#dot`), `<use href="#dot" />`, composable components, local `state`/`derive`, RGBA `Bitmap` + text fallback |
| [agent_feed.pact](agent_feed.pact) | Typed `port AgentSession` (`in thread: Thread`, `out inspect_diff`), live streaming pushes, schema/revision guards, intent emission |
| [paint.pact](paint.pact) | Vector `<svg viewBox>`, `<clipPath>`, `<path d="...">`, `<circle>` rasterized to `ui.pixel.Bitmap` / `Tile` |
| [review.pact](review.pact) | `<buffer mode="attached">` overlay with `port ReviewSession` and scoped extmarks |
| [surfaces.pact](surfaces.pact) | Live reactive `TestRun` panel with inline SVG progress bar, local filter/expand state, and `TestRunPort` |
| [transcript.pact](transcript.pact) | Composable `Entry` + `Conversation` over `ConversationPort` with local fold state and SVG status dots |
| [composer.pact](composer.pact) | Draft composer with references, queue, mode/model actions, and `ComposerPort` |
| [sessions.pact](sessions.pact) | Fleet session picker with SVG status dots + `Mail` thread over `SessionsPort` / `MailboxPort` |
| [requests.pact](requests.pact) | `Ask` permission/elicitation card + `Permissions` policy viewer over `AskPort` / `PermissionsPort` |
| [git.pact](git.pact) | `GitPatch` component, attached `GitBuffer`, `GitScene` (status + diffs + local unified/split state), and `EditReview` |
| [search.pact](search.pact) | Generation-guarded `Search` picker + `SearchList` over `SearchPort` / `ResultListPort` |
| [editor.pact](editor.pact) | Attached `Editor` diagnostics/presence, `Explorer` file tree, and `LanguageLens` |
| [operations.pact](operations.pact) | Tin workstation `Operations` preview & apply panel over `OperationsPort` |
| [bindings.pact](bindings.pact) | Interactive, filterable `Bindings` keymap catalog over `KeymapPort` |
| [workspace.pact](workspace.pact) | Top-level `Workspace` shell composing panes & overlays over `WorkspacePort` |

## Read it like a running editor

| Experience | Proposed source | Existing behavior to compare |
| --- | --- | --- |
| Open a workspace, split a window, change focus | [workspace](workspace.pact) | [display](../../environment/config/nvim/lua/agent_ui/ui/display.lua) and [surfaces](../../environment/config/nvim/lua/surfaces/init.lua) |
| Resolve a key in a mode and context | [bindings](bindings.pact) | [editor maps](../../environment/config/nvim/lua/config/keymaps.lua), [composer scopes](../../environment/config/nvim/lua/config/composer.lua) and [agent maps](../../environment/config/nvim/lua/agent_ui/settings/keymaps.lua) |
| Edit a real file, explore, inspect hover or complete | [editor](editor.pact) | [editor adapters](../../environment/config/nvim/lua/core/editor/), [plugins](../../environment/config/nvim/lua/plugins/) and [InfoLens](../../environment/config/nvim/lua/surfaces/InfoLens.lua) |
| Pick files, grep, list buffers, follow symbols or diagnose | [search](search.pact) | [sources](../../environment/config/nvim/lua/sources/) and [Picker](../../environment/config/nvim/lua/surfaces/Picker.lua) |
| Inspect hunks, stage, unstage, resolve conflicts and review agent edits | [git](git.pact) | [VGit configuration](../../environment/config/nvim/lua/plugins/git.lua), [bridge](../../environment/config/nvim/lua/agent_ui/vgit.lua) and [edit scopes](../../environment/config/nvim/lua/agent_ui/transcript/view/edits.lua) |
| Preview changes over unsaved source | [review](review.pact) | [Buffer](../../environment/config/nvim/lua/core/editor/Buffer.lua) and [edit history](../../environment/config/nvim/lua/agent_ui/edits/) |
| Choose agents, resume, fork, watch a swarm or reply | [sessions](sessions.pact) | [picker behavior](../../environment/config/nvim/lua/agent_ui/picker/README.md) and [fleet](../../environment/config/nvim/lua/agent_ui/fleet/) |
| Follow a stream, inspect output, open plans and live components | [transcript](transcript.pact) | [model](../../environment/config/nvim/lua/agent_ui/transcript/model/) and [view](../../environment/config/nvim/lua/agent_ui/transcript/view/) |
| Submit, steer, retarget, withdraw and edit drafts | [composer](composer.pact) | [PromptDestination](../../environment/config/nvim/lua/agent_ui/composer/PromptDestination.lua) and [queue](../../environment/config/nvim/lua/agent_ui/session/queue/) |
| Answer structured questions and manage permissions | [requests](requests.pact) | [presenters](../../environment/config/nvim/lua/agent_ui/asks/) and [gates](../../environment/config/nvim/lua/agent_ui/session/gates/) |
| Display lists, panels, live test results, terminals and scenes | [surfaces](surfaces.pact) | [MCP tools](../../environment/config/nvim/lua/nvim_mcp/tools/ui.lua) and [terminal state](../../environment/config/nvim/lua/core/system/vt/) |
| Paint particles and customize pixel coverage | [paint](paint.pact) | [Particles](../../environment/config/nvim/lua/ui/anim/Particles.lua) and [Bitmap](../../environment/config/nvim/lua/ui/pixel/Bitmap.lua) |
| Preview workstation operations and review effects | [operations](operations.pact) | [CLI dispatch](../../engine/src/router.zig) and [commands](../../engine/src/commands/) |

## How to interpret the files

- A file imports named declarations from sibling files. A view can attach
  to a buffer, contribute to a window or mount a surface. A component
  composes content. A painter works in a bounded drawing region. Lowercase
  elements are proposed library contracts. They should be replaceable.
- A parameter names a projected input supplied by the host. Types such as
  `Shell` and `SearchModel` describe data the examples need. Their fields
  have not been added to current Lua objects. Model adapters must preserve
  the [client boundary](../../environment/config/nvim/lua/agent_ui/client/README.md).
  The same view can receive native, external ACP or recorded session data.
- `window pane.target` selects the window used by nested `window current`.
  `group` composes contributions to one target. Register a shared buffer's
  contributions once per logical owner even when two windows display it.
  Keep selection, hints, presentation and follow policy per window.
  A `Foreign` pane stays under its plugin's control.
- `for … key` preserves identity within a parent. `match` selects one
  variant, `when` conditionally mounts a branch. `selection` and `value`
  are host event payloads. Actions see the source target captured at
  dispatch. Validation and authorization run again before a write.
- `bindings` illustrates defaults. The host resolves the focused control,
  active row, mounted parent and workspace in order. A consumed gesture
  stops there. A disabled destructive command does not fall through to an
  unrelated command. An unclaimed gesture remains Neovim's. User mappings,
  completion, terminal input and existing text objects stay host-owned.
  Bind compose only at eligible origins. Closing the picker restores the
  previous scope. Help should display the effective map.
- The runtime owns revision checks, scheduling and cleanup described in
  [the interaction contract](../pact.md#interaction-and-the-neovim-event-loop).
  It may discard a paint, never a user's input. A returned native failure
  must abort submission before an incomplete surface becomes visible.

## End-to-end acceptance scenarios

### From grep to a reviewed change

1. Open project grep with `<leader>/` from a transcript. Type a second
   query before the first finishes. Only the latest generation may update
   results. The current picker delays live queries by 120 ms and batches
   arriving results over 30 ms. Keep that policy in the collection owner.
   Local sources filter already collected entries.
2. Use `<C-v>` to open the selected result in a vertical split or `<C-q>`
   to send the **entire filtered set** to a list. Preserve the original
   jump target. A picker supplying a custom selection handler owns navigation.
3. With a result selected, `<leader>a` composes about that result. Changing
   the query invalidates stale locations. Failed submission keeps the draft.
4. When an edit arrives, show its patch once. Preview it over the live file.
   If the user types, refresh the proposal before applying any edit.
5. Open VGit status, select a file and press `s` to stage its hunk. Verify
   that `S` stages the file. Change the selection before a delayed response.
   The old response must not change the newly selected file.
6. In an agent revert preview, the same VGit mutation keys are unavailable.
   Only a current revert plan exposes confirm. Recheck the edit scope,
   revision and skipped files. Inspecting a diff cannot authorize a revert.

### From a session to a live panel

Open `:Agent`, load a stored conversation, fork from a reply and switch
between parent and child. Answer a child request using the scope supplied
by the permission owner. Stream a test result into a reply, expand a
failure, then pin the same mount beside the file. Transfer ownership or
present a second projection of the same feed. Never start a second job.
Close the session, deliver a late event and replay history. No stale event
may move focus, answer a request or rerun the suite.

### From a command to a plan

The proposed operations panel can group status and configuration,
artifact validation and export, recipe installation, linking, font setup,
MCP projection, lock checks, healing and upgrades. Display a plan only
when the command has an authoritative preview. Otherwise present status
or delegate to the existing command. Never infer write authority from a
button, invent a dry run or construct a shell command from rendered text.

## Limits and next work

This is an application design, not a port of VGit, search algorithms,
Neovim editing, LSP servers, agent inference, tool execution or the Zig CLI.
The host still supplies those services. The examples explore beyond the
first grammar. Package resolution, type declarations, action schemas,
event routing, native lowering and an actual renderer remain to be built.
Use [the design](../pact.md) for the evidence, verification requirements
and roadmap. Do not load these files during editor startup.

When a slice becomes executable, compare it to real behavior in two splits
and under cancellation. Promote its file to a checked fixture and link to
it here. Avoid keeping a second copy of the implementation in the proposal.
