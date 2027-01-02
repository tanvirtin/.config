# Vex roadmap

## Current status

**Active milestone — [pre-M6 language reset](#pre-m6-language-reset).** Start with the [current assignment](ledger.md#resume-here).

| Milestone                               | Status  | Delivered                                                                                                                                                                                                                             |
| --------------------------------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| M1–M2 — Boot, atomic bundles, tooling   | Done    | Atomic `.ljbc` writes, safe loader, `vex check`, `vex fmt`, `vex lsp`, pre-commit integration.                                                                                                                                        |
| M2.5–M2.6 — Engine layout and hardening | Done    | Three-layer repo layout, shared `foundation/`, split parser/backend files, IR verifier/walker, checker side tables, recovery diagnostics, conformance matrix.                                                                         |
| M3–M4 — Self-hosted runtime             | Done    | Direct host externs, static methods, callbacks, `try ... catch`, self-hosted Neovim view/buffer/host runtime, minimal `core.ljproto`.                                                                                                 |
| M4.5 — Test framework                   | Done    | Colocated `test` blocks, `editor/std/test.vex`, `vex test`, zero production bytes for tests.                                                                                                                                          |
| M5 — Async and reactive stores          | Done    | `async`/`await`, cancel-safe externs, `async derive`, keyed stores, store actions with drop/queue/latest modes, invariants, worker wakeups, rattle testing.                                                                           |
| M6 — Agentic UI language features       | Pending | Native streaming Markdown, `Json`/typed decode-encode, semantic `std/ui` + `<Flex>`, keyed `for ... key`, unified view projection and typed row actions, children/named `Children` props, user generics, `std/anim`, `vex --sandbox`. |
| M7 — Lua elimination                    | Pending | Port remaining first-party Lua into `editor/` in waves; move `*_spec.lua` to `vex test`; shrink `init.lua`.                                                                                                                           |
| M8 — Zero-plugin editor                 | Pending | Replace third-party plugins with Vex + Zig + `tin` recipes; retire `lazy.nvim`.                                                                                                                                                       |

## Architecture constraints

1. **Language and compiler are host-agnostic.** Core Vex, `std/`, and
   components must not encode Neovim or editor assumptions. No `editor.*`
   types, reads, actions, triggers, host surface declarations, or mount metadata
   in core. Host capabilities, content, and mounting arrive through explicit
   host classes, parameters, and a host-owned registry.
2. **Keep `std/` portable.** `editor/std/` must not import `editor/hosts/`.
   Neovim mounting, extmarks, windows, autocmds, and statusline wiring stay in
   `editor/hosts/nvim/`.
3. **Compiler stays in Zig 0.17.** Do not self-host the compiler in Vex. Vex owns
   its runtime, stdlib, tests, and applications; Zig owns compilation,
   formatting, LSP, Markdown, YAML, rasterization, and worker threads.
4. **Minimal keyword discipline.** Do not add `mutation`, `policy`, `resource`,
   `debounce`, `cache`, `describe`, `it`, or `expect` keywords. Use the existing
   `class`/`component` member models, named options, `test`, and `invariant`.
5. **Never hide Lua in Zig strings.** Missing capabilities belong in Vex or thin
   host adapters, not growing embedded Lua in `runtime.zig`. `core.ljproto` stays
   the minimal VM kernel.
6. **Preserve compatibility.** Keep Lua controllers ahead of same-named Vex
   components for `require()`; bundled components use `vex.get_module()`.
7. **Never delete a Lua module before its Vex replacement passes cold boot and
   child-Neovim (`-u NONE`) specs.**
8. **One render authoring model: `component`.** Compose UI with typed props and
   `Children` fragments. Treat `TextPlan`, `InteractivePlan`, `RowHit`, and
   `TextSpan` as host projection payloads produced by the framework, not a peer
   component abstraction. Manual plan builders may remain only as private
   host-performance escape hatches. Effects, async work, and lifecycle live in
   `class`; components own only render-local state.
9. **Three declaration kinds: `struct`, `class`, `component`.** `struct` is
   inert data; `class` is a reactive identity-bearing object with constructor
   arguments, state, derives, actions, and lifecycle; `component` is a render
   component. There are no keyed or singleton class/store declaration modes:
   instances are explicit values, module singletons are explicit exported
   `const` bindings, and multiple instances are owned explicitly or held in
   collections.
10. **Identity and ownership are explicit.** Never require producers to invent
    `Text` ids to retrieve language objects. Instance identity is the object
    reference; nested classes are either owned by their declaring outer
    instance or borrowed through constructor/prop injection. No global intern
    tables, weak-keyed store caches, or service locators.
11. **One syntax per construct.** Final Vex has one syntax per construct.
    End-only blocks are a hard cutover criterion, not a style preference.
    Legacy brace blocks are temporary migration input only; no permanent
    switch or dual syntax ships. Migrate the editor and tests to end-only
    syntax, then remove legacy parser branches and positive brace fixtures.
    Former block forms must be rejected with diagnostics, the canonical
    formatter emits end-only syntax, and record literals and other brace forms
    remain visually and grammatically distinct from blocks. Do not mark the
    reset complete until this cutover passes.

## One language across runtimes

**Current target: Neovim on LuaJIT.** Judge the redesign against real
editor workloads. Keep the portable core independent of Neovim through
explicit host adapters. Multiple runtimes remain a long-term direction.
Native compilation, systems memory features and a second host are outside
the current milestones.

Explore a systems programming path while designing the client. Keep language
semantics, host capabilities and code generation as separate decisions.

- **Shared core.** Values, patterns, errors, ownership and cleanup have one
  meaning. Application logic can use reactive state without a renderer.
- **Client.** Components, SVG, layout, input and mounting depend on a UI
  host. A client can also use headless services in the same process.
- **Headless.** A CLI, worker or service can use streams, timers and I/O
  through explicit capabilities. A headless build should exclude rendering
  code and diagnose transitive dependencies on unavailable capabilities.
- **Systems exploration.** Test a bounded streaming decoder with caller-owned
  buffers. Specify byte layout, integer overflow, borrowing across suspension,
  allocation limits and foreign calls before promising native execution or
  predictable latency. Track hidden allocations and GC pauses separately.
  Start on LuaJIT. A new backend requires its own decision and evidence.

Use the [agent harness](harness.md) as the first experiment. Replay one
recorded turn through a headless runner and an SVG client. Compare accepted
events, cancellation, permission decisions and cleanup. Only the client
mounts components. In process, both views may borrow a session. Across a
process boundary exchange versioned data and commands. Keep live objects,
permission authority and resource handles with their owner.

For now, draft 07 should trace component updates and unmount in Neovim.
Draft 08 should specify the Neovim host boundary. Draft 09 should measure
LuaJIT allocation, GC pauses and retained editor resources. Use headless
Neovim for tests. Defer the second-host replay and bounded decoder.

## Pre-M6 language reset

Keep the current editor working throughout the reset. The user approved
this sequence. The class and component examples below remain proposals.

### 1. Finish the language drafts

Follow the [ledger](ledger.md#resume-here) through components (07), modules
and hosts (08), runtime and memory (09), then library and application idioms
(10). During design, specify measurements and failure cases for later execution.

### 2. Consolidate the specification

Reconcile 00–10 into one proposed grammar and semantic contract. Resolve
conflicting examples, spellings, ownership rules and error paths. Record
accepted decisions and outstanding blockers in the ledger. Keep current
language documentation accurate until each behavior ships.

Use Lua’s readable `end` blocks, Rust’s exhaustive patterns and explicit
ownership, and Zig’s visible costs and error handling as design references.
Make reactivity, components and structured concurrency work together in Vex.
Keep Neovim on LuaJIT as the first target and preserve the portable core.

### 3. Write representative applications

Write the [agent harness](harness.md) in proposed Vex, tracing one turn from
request to cleanup. Use the following smaller cases to expose awkward syntax
or missing guarantees. Feed discoveries back into the specification.

Write the smallest complete examples before changing the grammar. For each,
show the intended spelling, a plausible mistake and its diagnostic, and the
observable result. Use the same rules in a headless test and a mounted UI.

- **Edit a value.** In [the permissions panel](../../editor/plugins/permissions.vex),
  cycling one rule must update the count once and leave the previous snapshot
  unchanged. Specify what assignment, argument passing and nested writes do
  for structs and collections. Resolve [VEX-004](issues.md#vex-004--mutable-local-can-change-immutable-parameter)
  before relying on snapshots for rollback.
- **Share a client.** Mount two components on one client. Closing either
  component releases only its subscriptions. Closing the owner releases
  the client. Show where construction, borrowing and teardown appear in code.
- **Replace a request.** Start two searches, finish the older one last, then
  close the owner during a third request. Specify which results, failures and
  pending flags the UI can observe and who releases each host handle.

Prefer one obvious way to express each operation. Remove redundant forms,
document rejected alternatives and agree on examples before committing to
keywords, object layout or dependency tracking algorithms.

### 4. Implement the language in isolation

After the examples and specification agree, implement vertical slices through
the lexer, parser, type and ownership checks, lowering and code generation.

Turn the examples into positive and negative compiler fixtures. Compare
observable results on both backends against the written expectations.
Keep a simple reference implementation for differential testing.

### 5. Optimize and harden

Profile bytecode, allocations, lifecycle and runtime behavior. Measure allocations,
retained memory, update latency and render counts for the same workloads
before and after each change. Reject speedups that change behavior.

#### Verify failure and cleanup paths

For each resource record its owner, acquisition point and release path.
Exercise partial construction, cancellation, thrown host errors, failed
invariants, repeated destruction, late callbacks and reentrant updates.
Run repeated create, mount, update, unmount and destroy cycles under varied
schedules. Save failing seeds and turn each failure into a regression test.

Require live counts for instances, dependency edges, timers, subscriptions,
tasks and host handles to return to baseline after draining pending work.
Check collectability separately with weak references and forced GC in tests.
Track retained memory across warmed batches and explain any persistent growth.
A stable heap alone cannot establish that host resources were released.
Resolve or explicitly bound every known trap in the pilot path before rollout.

### 6. Reintegrate and rewrite in stages

Use the permissions panel as the first candidate. Compare behavior, startup,
render cost and teardown with the existing implementation. Verify cold boot,
child Neovim with `-u NONE` and the MCP handshake. Keep the old path available
until parity is demonstrated. Use the pilot results to decide whether to
adapt or rewrite each remaining subsystem before resuming broader migration.

### Proposed language changes

1. **Replace `store` with `class`.** Add explicit constructor parameters,
   remove keyed stores and implicit singleton stores, and replace
   subscriber-driven keyed caches with explicit instance ownership. Nested
   classes are owned when constructed in the parent and borrowed when injected.
   Effects, async derives, actions, timers, invariants, and lifecycle live on
   classes.
2. **Rename `view` to `component`.** Components take typed props, keep
   render-local state/derive only, and project the render tree. Remove
   lifecycle/event/timer hooks from components; those belong in classes. Retire
   `popup`, `panel`, and `statusline` declarations; the host owns mount kind,
   keymaps, commands, dimensions, and windows.
3. **Remove built-in `editor.*`.** Delete editor types (`BufferId`,
   `EditorBuffer`, `EditorCursor`, `EditorDiagnostic`), reads/actions, store
   triggers, editor-deps/IR/backend/bundle metadata, optimizer fast paths, and
   Neovim autocmd generation from core. Expose editor state and actions through
   explicit host classes and capabilities.
4. **Remove dead surface and drift.** Delete the unused `port` keyword, resolve
   the dead `editor/std/host.vex` (repurpose as a host registry contract or
   delete it), remove the stale `extern "nvim"` guard, reject user-declared
   methods on structs (only class, extern/opaque, and built-ins), and align
   grammar/docs with the implemented class/component member sets.
5. **Reduce host coupling.** Replace generated runtime checks for `vim` with
   injected host capabilities; stop embedding `editor/hosts/nvim` sources into
   the compiler runtime. Consolidate repeated primitive `extern` wrappers in
   portable `std/` modules and typed host modules.

## Target class and component model

The client/panel showcase fixes the canonical shape of the pre-M6 reset.

### Declaration kinds and members

- **`struct` — inert data.** Fields and defaults only, constructed literally as
  `SessionSummary { key: "a", ... }`. User-declared methods are forbidden;
  helpers are free functions. Structural value semantics, safe for JSON/FFI.
  Fixed slot layout, literal construction, constant-index reads; no metatable,
  masks, closures, or lifecycle. Classes never add metadata to data paths.
- **`class Name(args)` — explicit reactive object.** Constructor arguments are
  immutable private fields. Members are `state`, `private state`, `derive`,
  `async derive`, `function`, `private function`, `async (latest) function`, `invariant`,
  `on destroy`, and `timer name every ms when condition`. Construction
  activates the instance.
- **`component Name(props...)` — render component.** Typed props plus
  `Children`, render-local `state`, `derive`, `const`, and `function`, and events
  `on:change`, `on:submit`, `on:activate`. Inputs own `value`, `debounce`,
  `prompt`, and `placeholder`; lists use keyed `for item in visible key item.key`.
  No lifecycle, timers, async work, or effects.
- **Methods scope.** Methods live only on classes, `extern`/`opaque` host types,
  and built-ins. Built-ins are compiler intrinsics; a user-declared method on a
  `struct` is a compile error.
- **No statics.** Classes are types/constructors only. Static constants are
  module `const`, static helpers module `function`, and shared reactive objects are
  explicit exported `const` instances composed at the app/host root and
  destroyed by their owner. No static mutable/reactive state, no companion
  namespace, and no keyed or singleton store syntax.
- **No `self` receiver.** Members resolve in class scope without `self.`;
  nested closures capture the receiver. A read-only `self` value exists only for
  passing the instance outward, and method values are not detached — pass
  `function() { client.refresh() }`.

### `state` versus `derive`

- **`state`** is assignable source of truth: one slot, one bit, mutated only by
  its class. **`derive`** is a read-only formula over state: no setter, evaluated
  at construction and recomputed at commit; assigning or mutating it is a
  compile error. A no-arg pure method read repeatedly by render or other derives
  is a derive that has not admitted it yet; methods are for parameterized
  behavior and commands.
- **Commit and purity.** State assignments batch at the action boundary and mark
  field bits dirty. Derived `read_mask`s are topologically sorted with cycle
  checks; dirty derives recompute before observers are notified. Derives are
  pure: no state assignment, action calls, or editor effects, which keeps
  evaluation atomic and rollback-safe.
- **Why not all state or plain methods.** Manually maintained projections drift
  from their inputs, expose intermediate states inside actions, and notify on
  every mutation rather than value changes. Methods recompute per read, have no
  dependency mask or cached value, and may perform effects. Derive gives one
  definition, cached reads, selective bits, and atomic recompute. Keep `state`
  only for independent inputs: user intent, fetched payloads, timer/host facts,
  accumulated history.
- **Async derive.** `async derive` is the keyed async state machine over a
  `Text`/`Text?` state key, yielding `.idle`, `.loading`,
  `.refreshing(previous)`, `.ready(value)`, and `.failed(error, previous)`,
  with `debounce`, `cache`, `keep_previous`, and `invalidate(key)`. Its key and
  task belong to the instance's active life, not to subscriber counts.
- **Component-local derive.** A component's `derive` is a render-local binding
  evaluated fresh each render; no cache, mask, or subscription.
- **Action status.** `refresh.pending` and `send.pending` share the bit space
  with state, so `derive busy = refresh.pending or send.pending` is ordinary
  dependency tracking. Async actions use explicit modes (`latest`), typed
  `Error?` returns, and explicit rollback (restore `draft` on failure).

### Identity, ownership, and destruction

- **Identity is the reference.** Classes compare by reference; they are not
  structurally copied, compared, or JSON-encoded; a struct holding a class
  reference copies the reference. Two instances are independent.
- **Ownership is explicit.** Owned nested classes
  (`private state connection: Connection = Connection(transport)`) are destroyed
  by their owner; borrowed collaborators arrive through constructor arguments or
  props, are never destroyed by the borrower, and must outlive it.
- **`destroy()` is terminal and idempotent.** It runs own `on destroy` handlers
  in declaration order, then destroys owned children, cancels timers, extern
  subscriptions, async actions, and async derives, ignores late completions,
  runs `on_destroy` listeners once, and clears instance tables to release
  references. Using a destroyed instance is an explicit runtime error, not
  stale reads. `subscribe` and `on_destroy` handles are idempotent and no-ops
  after destroy.
- **No subscriber-driven lifetime.** Subscribers and components never mount or
  destroy a class. No global intern tables, weak-keyed caches, or finalizer-only
  cleanup; dev/test leak accounting uses weak references only.

### Subscriptions and reactive propagation

- **Per-class bit layout.** States, derives, async snapshots, and action status
  fields share one static bit layout per class.
- **Tracked reads, per-instance edges.** Own-field derives use their static
  `read_mask`. Cross-instance reads inside a derive or component render record
  `(instance, bit)`; edges reconcile on re-evaluation and detach on destroy or
  render unmount. A derive reading `connection.online` or a component reading
  `client.sessions` installs the edge without manual `subscribe`. One instance
  feeds many components and other classes.
- **Transactional propagation.** Dirty state propagates through a queue to a
  fixpoint; derives recompute topologically and only changed values enter the
  outbound mask. External observers receive one notification per changed
  instance after the fixpoint; no mid-flush reentrant callbacks. Failed actions
  restore snapshots, recompute, and propagate only net changes.
- **Cycles and API.** Same-class derive cycles are compile errors; cross-instance
  cycles are rejected at runtime like invariant violations. Public surface is
  coarse `subscribe(function()) -> function()` for external/headless observers and
  `on_destroy(function()) -> function()`; components observe implicitly.

### Hosts, capabilities, and headless use

- **Hosts own surfaces.** One class instance feeds both `AgentPanel` and
  `AgentStatusBar`; the host registry decides whether a component mounts as a
  popup, panel, or statusline. No `popup`, `panel`, or `statusline`
  declarations.
- **Capabilities are values.** Host boundaries use typed `extern "agent"` async
  functions (`-> T, Error?`) and injected callback structs (`Transport` with
  `function()` and `function(Text, Text) -> Text` fields) instead of ambient globals.
- **Headless by construction.** Classes and module helpers run under colocated
  `test` blocks without mounting a component or host.

## Milestone 6 — Agentic UI language features

Implement in dependency order before resuming broad Lua porting:

1. **Native streaming Markdown (`engine/src/lang/markdown/` + `<markdown>`).**
   Incremental CommonMark/GFM subset with O(active tail block) updates, partial
   fence/span recovery, tables, concealed links, and typed `blocks` renderers for
   `svg`, sandboxed `vex`, or custom user components. Stream chunks must match
   one-shot parsing byte for byte.
2. **`Json` and typed JSON.** Built-in `Json` enum plus compiler-derived
   `json.decode<T>` / `encode`, preserving unknown fields such as `_meta`.
3. **Core text/list stdlib.** Concise `editor/std/str.vex` and `list.vex`
   abstractions over LuaJIT string/list operations.
4. **Keyed row memoization and stream batching.** `for item in list key item.id`
   avoids re-projecting unchanged blocks; coalesce token bursts to one frame.
5. **Semantic UI.** Closed `tone`, `surface`, `weight` tokens; `<Flex>`, `<Row>`,
   `<Col>`, `<Pane>`, `<Spacer>`, and high-level widgets.
6. **Unified component composition and projection.** Make `component` the
   canonical UI composition primitive. Add direct component projection for tests
   and host boundaries, plus typed row actions and hit targets so components can
   produce `TextPlan` and `InteractivePlan` output without hand-written plan
   builders.
   Keep plans as framework/host payloads, retire public `build_* -> *Plan`
   component APIs, and remove feature-specific plan DTOs such as `HintPlan`.
   Migrate existing `HintBar`, `InfoLens`, picker, and surface builders after
   projection and keyed-row parity are proven; retain manual builders only as
   private hot-path adapters.
7. **Composition and generics.** Children and named `Children` props, with
   generics on structs, classes, enums, functions, and components. Prefer
   `Children` props over a second slot syntax unless real usage proves the need.
8. **Sandbox mode.** `vex --sandbox --emit ljbc` rejects all `extern`
   declarations and compiles ephemeral components without touching
   `editor/dist/vex.ljbc`. Sandboxed components receive read-only host data and
   declared UI intents only.
9. **Native animation.** `editor/std/anim.vex` replaces old animation modules
   and rewrites remaining imperative components.

## Milestone 7 — Lua elimination waves

Move one observable behavior and its tests at a time. Delete intermediate
adapters and caches when a feature no longer needs them. Keep host operations
explicit so other targets can supply their own bindings.

| Wave                                      | Scope                                                                                                                                                                 | Exit gate                                                                                                                                                                                                   |
| ----------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **A — Pure core**                         | `lua/compact.lua`, `lua/core/utils/*`, `lua/core/text.lua`, `lua/ui/shimmer.lua`, `lua/ui/markup.lua`, `lua/ui/widgets.lua`                                           | `vex test --pure`, `vex check`, `vex fmt --check`, `make test` green.                                                                                                                                       |
| **B — Editor/system core**                | `lua/core/event.lua`, `lua/core/Timer.lua`, `lua/core/editor/*`, `lua/core/system/*`, `lua/core/schema/*`                                                             | Core tests pass under `vex test`; cold Neovim boot and startup benchmark green.                                                                                                                             |
| **C — Surfaces and UI**                   | `lua/surfaces/*`, `lua/ui/Lens.lua`, `lua/ui/hl.lua`, `lua/ui/guides.lua`, `lua/ui/notifier/*`, `lua/ui/pixel/*`; replace old `lua/ui/anim/*` and `lua/ui/markdown/*` | Surface, UI, and visual look specs pass in Vex + Zig.                                                                                                                                                       |
| **D — Agent runtime, ACP, MCP, Agent UI** | `lua/acp/*`, `lua/agent/*`, `lua/nvim_mcp/*`, `lua/agent_ui/*`, `lua/sources/*`, `lua/features/*`                                                                     | Port subpackage by subpackage: `acp` → `agent` → `nvim_mcp` → `agent_ui/session` → transcript → composer → picker. Full suite, `--rattle`, live `:Agent`, native worker, and `:checkhealth agent_ui` green. |
| **E — Thin Neovim shim**                  | Remaining `lua/config/*`, `lua/ui/vex.lua`, `init.lua`, remaining `*_spec.lua`                                                                                        | `init.lua` loads `editor/dist/vex.ljbc` and calls `hosts.nvim.start()` in under 30 lines; zero first-party Lua outside the shim; cold boot under 5 ms with `errmsg == ""`.                                  |

## Milestone 8 — Zero-plugin editor

| Phase  | Replace                                                          | With                                                                                                        |
| ------ | ---------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| **8a** | Monokai, devicons, lualine, bufferline                           | Vex theme/icons, semantic tokens, statusline and tabline.                                                   |
| **8b** | LSP/treesitter/mason/conform/lint/autopairs/guess-indent plugins | Native Neovim LSP config, `tin` recipes and tree-sitter queries, Vex format/lint/autopairs/indent features. |
| **8c** | `snacks.nvim` picker/explorer/indent/quickfile, `which-key.nvim` | Zig fuzzy scorer FFI, Vex picker/explorer/guides/which-key.                                                 |
| **8d** | `vgit.nvim`                                                      | Vex + Zig `libtin_git` with `class RepoClient(root)`, async derives, queued staging mutations.              |
| **8e** | `blink.cmp`, `LuaSnip`, `friendly-snippets`, `lazy.nvim`         | Vex completion, native snippets, Zig fuzzy matcher, semantic popup/markdown preview, no plugin manager.     |

## Performance backlog

Current measured wins and remaining bottlenecks are recorded in
[benchmarks.md](benchmarks.md). Active targets:

- reduce remaining NYI trace aborts on hot projection, patch, and store paths;
- lower projection allocations and prefer `TNEW`/`TDUP`/multi-operand `CAT` in
  bytecode emission;
- preserve O(viewport) decoration cost for very large panels;
- keep struct construction and field reads slot-indexed and literal-based with
  no metatables, masks, or per-instance closures on data paths;
- keep cold `editor/` bundle load and initialization under `0.5 ms`.

## Verification gates

Run before every commit:

1. Cold headless Neovim check:
   ```sh
   nvim --headless \
     -c 'lua assert(vim.v.errmsg == "", vim.v.errmsg); assert(vim.g.mapleader == ","); assert(vim.o.tabstop == 2)' \
     -c 'qa!'
   ```
2. Engine and compiler:
   ```sh
   cd engine && zig fmt --check src tests build.zig && zig build && zig build test-unit && zig build architecture
   cd engine && zig build test-vex
   ```
3. Bundle and editor checks:
   ```sh
   make -C environment/config/nvim vex
   nvim --headless -u NONE -l engine/tests/lang/vex/bundle_verify.lua \
     editor/dist/vex.ljbc editor environment/config/nvim
   make -C environment/config/nvim check
   make -C environment/config/nvim architecture
   make -C environment/config/nvim test
   ```
4. Startup regression gate whenever touching `init.lua`, `lua/ui/vex.lua`,
   bundle loading, or `hosts/nvim/`:
   ```sh
   make -C environment/config/nvim bench-startup STARTUP_ARGS="--output /tmp/before.json"
   # apply change
   make -C environment/config/nvim bench-startup STARTUP_ARGS="--baseline /tmp/before.json"
   ```
   A median regression over 10% fails; each run uses two warmups and twenty
   measured boots per mode.
