# Vex End-to-End Roadmap: Complete Lua Replacement

> **Audience:** Engineering agents and contributors continuing Vex development after commit `67bf4d1`.
> **Related specs:** [spec.md](spec.md) · [grammar.md](grammar.md) · [correctness-plan.md](correctness-plan.md) · [perf-plan.md](perf-plan.md) · [benchmarks.md](benchmarks.md)

## 1. North Star & Architectural Boundary

**Goal:** Author 100% of Tin's Neovim runtime, UI framework, editor behavior, and configuration in **Vex** (`.vex`), compiled ahead-of-time to a single LuaJIT 2.1 bytecode bundle (`dist/vex.ljbc`), leaving only a minimal (< 30-line) `init.lua` bootstrap shim required by Neovim's startup contract.

**What stays where:**

| Layer | Owner | Why |
| --- | --- | --- |
| Compiler, formatter, typechecker, LSP, CLI (`vex`) | **Zig 0.17** (`engine/src/vex/`) | Native speed, standalone binary, zero runtime dependency, comptime safety. Do **not** self-host the compiler in Vex. |
| Execution VM & editor host | **LuaJIT 2.1 inside Neovim** | In-process VM (`--emit ljbc` primary target; `--emit nvim` differential oracle). |
| Minimal VM intrinsics (`core.ljproto`) | **Tiny kernel (< 300 LOC)** | Only primitives Vex cannot express itself (checked index trap, reactive cell primitives, `extern` resolver). |
| Neovim stdlib, host runtime, UI framework, apps, config | **Vex** (`environment/config/nvim/vex/`) | Type-checked, formatted, linted, and compiled as one unit. Zero handwritten `.lua` files and zero Lua-in-Zig host strings. |

**Core architectural rule:** Replacing Lua means **writing the runtime and applications in Vex**, *not* deleting `.lua` files while hiding 2,700+ lines of untyped Lua inside multiline string literals in [engine/src/vex/backend/runtime.zig](../../engine/src/vex/backend/runtime.zig).

---

## 2. Rule 0: Non-Negotiable Safety Gates

These rules prevent editor outages and silent regressions. **No milestone or commit may bypass them.**

1. **Cold-boot Neovim gate on every change:**
   Before committing any change touching `init.lua`, `lua/ui/vex.lua`, `vex/`, or `engine/src/vex/`, run a fresh headless Neovim boot and assert zero errors and applied config:
   ```sh
   nvim --headless \
     -c 'lua assert(vim.v.errmsg == "", vim.v.errmsg); assert(vim.g.mapleader == ","); assert(vim.o.tabstop == 2)' \
     -c 'qa!'
   ```
2. **All five verification suites must pass:**
   - Zig engine & compiler: `cd engine && zig fmt --check src tests build.zig && zig build && zig build test-unit && zig build architecture`
   - Vex differential & host conformance: `cd engine && zig build test-vex`
   - Vex bundle build + tree-sitter check: `make -C environment/config/nvim vex && nvim --headless -u NONE -l engine/tests/vex_bundle_verify.lua environment/config/nvim/dist/vex.ljbc environment/config/nvim/vex environment/config/nvim`
   - Lua lint + architecture: `make -C environment/config/nvim check && make -C environment/config/nvim architecture`
   - Full Neovim test suite (including child-`nvim` visual specs): `make -C environment/config/nvim test`
3. **Never delete a `.lua` module before its `.vex` replacement is compiled, tested, and verified in a cold boot.**
   Watch out for child `nvim -u NONE` harnesses (`lua/agent_ui/sim/*_spec.lua`, `picker_scene.lua`, `scripts/test_helper.lua`) that bypass `init.lua`.
4. **Never grow embedded Lua in `runtime.zig`.**
   Every new capability belongs in Vex (`vex/std/`), not in `writeCore` / `writeViews` / `writeHost`.
5. **Re-entrancy-safe loader:**
   Any `package.loaders` hook must guard against re-entrancy (`vex._loading`) so lazy Neovim requires (`vim.fs`, `vim._system`, etc.) triggered during bundle loading or rebuilding never recurse infinitely.

---

## 3. Current Baseline (Starting Point)

As of commit `67bf4d1`:
- **Working:** Zig compiler (~15.7k LOC), `--emit ljbc` + `--emit nvim` dual backends, hierarchical `--root` bundling, `package.loaders` hook with re-entrancy guard, Pact completely purged, Wave 1–3 UI views migrated to `.vex`, `dist/vex.ljbc` cold-loads in ~0.4 ms, 60/60 Lua architecture checks pass, Zig unit + architecture checks pass.
- **Technical debt that blocks true Lua elimination:**
  1. [engine/src/vex/backend/runtime.zig](../../engine/src/vex/backend/runtime.zig) embeds **~2,700 lines of untyped Lua** (`writeCore`, `writeViews`, `writeHost`) compiled into binary `.ljproto` blobs — bypassing `luacheck`, `stylua`, LSP, and architecture checks.
  2. **No Vex developer tooling** (`vex check`, `vex fmt`, `vex lsp`): every `.lua` file replaced by `.vex` currently trades away `lua_ls`, `luacheck`, and `stylua`.
  3. **Wave 1–3 views do not use declarative UI syntax**: `ask_card.vex`, `permissions_view.vex`, `plan_panel.vex`, `location_list.vex`, `info_lens.vex`, and `transcript_winbar.vex` are imperative `lines.push(...)` + `byte_len(...)` + `spans.push(TextSpan { ... })` builders.
  4. **Bundle rebuild safety**: `vex.build_bundle()` writes directly to `dist/vex.ljbc` rather than atomically renaming from a temp file, and stale-bundle fallback is silent on startup.
  5. **Language gaps for self-hosting `vex/std/`**: Neovim host code needs clean typed FFI/API bindings, first-class closures/callbacks, typed optional-field tables for Neovim API dicts, and structured error handling around fallible `vim.api` calls.

---

## 4. Phased Implementation Plan

Execute milestones **in order**. Do **not** rush ahead to Wave A–E Lua deletion (Milestone 6) before Milestones 1–4 are complete — otherwise every deleted Lua file increases tooling blindness and runtime fragility.

---

### Milestone 1: Bulletproof Boot, Atomic Builds & Regression Gates

**Objective:** Make it impossible for a `.vex` syntax error or stale bundle to brick Neovim startup.

1. **Atomic bundle writes in `vex_main.zig` and `lua/ui/vex.lua`:**
   - Write compiled bytecode to `<out>.tmp.<pid>` and atomically rename to `dist/vex.ljbc` only after compilation succeeds.
   - Never truncate or corrupt an existing `dist/vex.ljbc` on compiler failure.
2. **Visible, non-fatal rebuild failures on startup:**
   - Keep `vex._loading` re-entrancy guard in `lua/ui/vex.lua`.
   - If `vex.build_bundle()` fails while a previous `dist/vex.ljbc` exists, fall back to the last-known-good bundle AND record `vex._last_build_error`, surfacing it via `vim.schedule` / `ui.notifier.warn` after `VimEnter` (never silently hiding stale modules).
   - If no `dist/vex.ljbc` exists at all, fail with the compiler diagnostic rather than an opaque `module not found`.
3. **Add cold-boot smoke test to `zig build test-vex`:**
   - Spawn `nvim --headless` with the real `environment/config/nvim/init.lua` (isolated `XDG_STATE_HOME` / `XDG_DATA_HOME` or clean startup) and assert:
     - `vim.v.errmsg == ""`
     - `config.jit`, `config.options`, `config.diagnostics` executed
     - `vex.load_bundle()` succeeded with zero re-entrant errors
     - Removing `package.loaded['vim.fs']` and `vex._bundle` before `require('config.options')` succeeds.
4. **Source-mapped tracebacks verification:**
   - Add a conformance test asserting that a runtime trap/error inside `dist/vex.ljbc` produces a Lua traceback containing the `.vex` filename and exact 1-based line number.

**Exit criteria:**
- Intentional syntax error in any `.vex` file leaves Neovim bootable on the last-known-good bundle and displays the exact `.vex:line:col` diagnostic on startup.
- `zig build test-vex` includes the cold-boot and traceback checks and passes green.

---

### Milestone 2: Vex Developer Tooling (`vex check`, `vex fmt`, `vex lsp`)

**Objective:** Restore parity with (and beat) `lua_ls` + `luacheck` + `stylua` before migrating more of the codebase out of Lua.

1. **`vex check` subcommand (`engine/src/vex_main.zig`):**
   - Typecheck one or more `.vex` files (or `--root <dir>`) without emitting bytecode.
   - Emit structured `path:line:col: error: message` diagnostics (and `--json` for editor integration).
   - Wire into `.githooks/pre-commit` and `environment/config/nvim/Makefile` (`make check` runs `vex check` alongside `luacheck`).
2. **`vex fmt [--check]` subcommand (`engine/src/vex/fmt.zig`):**
   - Canonical AST-based formatter for `.vex` (2-space indent, consistent braces, sorted `use` blocks, normalized struct literals).
   - Wire `vex fmt --check` into `make format-check` and `make check`.
3. **`vex lsp` subcommand (`engine/src/vex/lsp.zig`):**
   - Lightweight JSON-RPC stdio LSP server in Zig reusing `lexer`, `parser`, `lower`, and `types`:
     - `textDocument/publishDiagnostics` on open/change/save (live parse + type errors)
     - `textDocument/hover` (resolved Vex type signature & doc comments)
     - `textDocument/definition` (jump to struct, enum, fn, store, view, and `use` targets)
     - `textDocument/documentSymbol` (outline of top-level declarations)
     - `textDocument/formatting` (delegates to `fmt.zig`)
   - Configure Neovim to attach `vex lsp` automatically for `filetype=vex`.
4. **Contextual keyword ergonomics (`engine/src/vex/parser.zig`):**
   - Allow non-ambiguous keywords (`event`, `key`, `state`, `panel`, `popup`, `view`, `timer`, `port`, `statusline`) as struct field names and member access identifiers (`hit.event`, `opts.key`) — OR document and enforce a crisp diagnostic pointing out reserved field names. Allowing contextual field names eliminates an entire class of friction when modeling Neovim/domain structs.

**Exit criteria:**
- Editing any `.vex` file in Neovim gives live diagnostics, hover types, go-to-definition, and format-on-save via `vex lsp`.
- `make -C environment/config/nvim check` validates both `.lua` and `.vex` files.

---

### Milestone 3: Language Capabilities for a Self-Hosted Neovim Runtime

**Objective:** Close the exact language gaps that currently force `writeViews` and `writeHost` to be written as Lua strings inside `engine/src/vex/backend/runtime.zig`.

Audit every construct used in `runtime.zig` lines 405–2696 and add clean, minimal, LuaJIT-native support in Vex:

1. **Typed Neovim API bindings (`vex/std/nvim.vex`):**
   - Replace ad-hoc shims in `writeCore` (`set_opt_str`, `set_g_str`, `sign_define`, etc.) with a systematic `extern "vim.api"` / `extern "vim.uv"` / `extern "vim.keymap"` / `extern "vim.fn"` binding mechanism.
   - Support calling nested Lua table paths in `extern` (e.g. `extern lua "vim.api" { ... }`, `extern lua "vim.uv" { ... }`, `extern lua "vim.keymap" { ... }`) without needing custom target branches in `runtime.zig`.
   - Zero-cost direct lowering: `extern lua "vim.api" { fn nvim_buf_set_lines(...) }` compiles directly to a cached upvalue/local reference to `vim.api.nvim_buf_set_lines` — zero wrapper table, zero runtime schema validation overhead on trusted stdlib calls (`trusted extern` or compile-time checked boundary).
2. **Optional-field structs / config bags (for Neovim API options):**
   - Neovim APIs (`nvim_open_win`, `nvim_buf_set_extmark`, `nvim_create_autocmd`, `vim.keymap.set`) take partial option tables with many optional fields.
   - Support default field values on structs (e.g. `border: Text? = none`, `silent: Bool = true`) so callers only specify fields they care about, and `none` fields are omitted (evaluating to Lua `nil`) with zero extra table allocation.
3. **First-class closures & callbacks:**
   - Ensure typed function values (`fn(...) -> T`) can capture locals cleanly (both `const` immutable upvalues and `let` mutable upvalues where needed for handles/timers) and be passed directly to Neovim callbacks (`nvim_create_autocmd`, `vim.keymap.set`, `uv_timer:start`, `vim.schedule`, `on_hit`, `on_close`).
   - Verify both `--emit ljbc` and `--emit nvim` handle upvalue lifetime (`UCLO`) correctly and trigger 0 unnecessary allocations.
4. **Scoped fallible calls (`try` / `pcall` boundary):**
   - Support `pcall`-equivalent error catching in Vex (`try expr catch err { ... }` or `Result<T, Error>`) for inherently racy Neovim handle calls (`nvim_win_close`, `nvim_buf_delete`, `nvim_win_set_cursor`).
5. **Opaque handle methods or module functions:**
   - Keep Vex free of metatable OOP (per [spec.md](spec.md) §1), OR define a clean zero-cost `impl` / struct-method sugar that compiles to static direct function calls (`Handle.close(h)` with zero metatable lookup) — crucial so callers like `handle.is_valid()` / `handle.update(plan)` remain ergonomic AND JIT-friendly.

**Exit criteria:**
- Every language feature above has conformance tests under `zig build test-vex` passing across `--emit ljbc` and `--emit nvim` in both `JIT on` and `JIT off` modes.
- A prototype of `vex/std/nvim.vex` can open a floating window, write lines, set extmarks, attach a keymap + autocmd, and tear down cleanly with zero custom glue in `runtime.zig`.

---

### Milestone 4: Self-Host the Runtime in Vex & Gut `runtime.zig`

**Objective:** Move all ~2,400 lines of Neovim host and view plumbing out of Zig string literals into real, type-checked, linted `.vex` files under `environment/config/nvim/vex/std/`.

1. **Create `vex/std/` standard library:**
   - `vex/std/nvim.vex` — typed `vim.api`, `vim.keymap`, `vim.uv`, `vim.fn`, `vim.opt` bindings.
   - `vex/std/buffer.vex` — buffer patching (`patch_buffer`), diffing, dirty-range extmarks, viewport decoration provider.
   - `vex/std/window.vex` — window sizing, anchoring, relative/float/split geometry, backdrop integration.
   - `vex/std/host.vex` — `mount_plan`, `mount_panes`, pane tree layout, TTL timers, keymap binding, hit dispatch, `WinClosed`/`BufWipeout` teardown.
   - `vex/std/view.vex` — statusline, popup, and panel host activation, registry ownership tokens, atomic reload staging.
2. **Compile `vex/std/` directly into the bundle (delete `host.ljproto` and `views.ljproto`):**
   - `writeHost` and `writeViews` in `engine/src/vex/backend/runtime.zig` are deleted completely.
   - `engine/src/vex/backend/runtime.zig` shrinks from **~2,700 LOC to < 300 LOC** (strictly VM/store/index intrinsics in `core.ljproto`).
3. **Add a Zig architecture ratchet in `engine/tests/architecture/rules.zig`:**
   - Cap embedded Lua string lines inside `engine/src/vex/backend/runtime.zig` at `<= 350` lines so untyped Lua can never creep back into Zig.
4. **Verify performance parity:**
   - Run `nvim -u NONE -i NONE --headless -l engine/tests/vex_bench.lua engine/zig-out/bin/vex` and record updated numbers in [benchmarks.md](benchmarks.md).
   - Gate: no regression vs. Phase 5a numbers (statusline `<= 0.6 µs` / `0 NYI`; 5,000-row append `<= 120 µs`; cold load `<= 0.5 ms`).

**Exit criteria:**
- `host.ljproto` and `views.ljproto` deleted; `runtime.zig` under 350 lines of embedded Lua.
- All 4,250+ Neovim tests + `zig build test-vex` + benchmarks green.

---

### Milestone 5: Close the Declarative UI Ergonomics Gap

**Objective:** Make Vex's declarative UI syntax genuinely better than imperative `lines.push` / `byte_len` / `spans.push` builders for real Neovim buffers — not just toy demos.

1. **Audit Wave 1–3 views (`ask_card.vex`, `permissions_view.vex`, `plan_panel.vex`, `location_list.vex`, `info_lens.vex`, `transcript_winbar.vex`):**
   - Document the exact reasons each view fell back to manual `lines.push` + `byte_len` + `TextSpan`:
     - Highlight group names (`"UiTitle"`, `"UiMuted"`, `"UiAccent"`) vs. hex colors (`fill="#7aa2f7"`).
     - Automatic column/byte offset tracking across inline spans on one row.
     - Attaching typed hit/action metadata (`RowHit`) directly to a rendered row.
     - Optional/conditional rows and `for` loops without boilerplate span bookkeeping.
     - Returning a reusable `TextPlan` / `InteractivePlan` (for embedding inside existing buffers or markdown renderers) in addition to standalone mounted hosts.
2. **Extend Vex's declarative view lowering (keeping pure SVG for graphics/layout):**
   - Allow theme highlight groups (`hl="UiTitle"` or semantic style tokens) in declarative text/span elements without forcing compile-time hex baking when a dynamic/theme highlight group is intended.
   - Support declarative row hit annotations (`on_hit(...)` / `hit={...}`) that compile directly to flat `hits` arrays with zero manual `lines.len - 1` arithmetic.
   - Allow `view` components to project directly to `TextPlan` / `InteractivePlan` with automatic `col_start` / `col_end` tracking compiled into tight `CAT` + flat-array emission.
   - Reserve `<svg>` (`<rect>`, `<circle>`, `<path>`, `<clipPath>`, `<defs>`) for actual vector/pixel/canvas graphics and multi-pane spatial layouts where SVG geometry shines.
3. **Rewrite Wave 1–3 views declaratively:**
   - Migrate `plan_panel.vex`, `info_lens.vex`, `location_list.vex`, `permissions_view.vex`, `ask_card.vex`, and `transcript_winbar.vex` off manual `byte_len` / `col += n` arithmetic.
   - Measure net LOC reduction and verify zero runtime/allocation regressions.

**Exit criteria:**
- Every production UI view in `environment/config/nvim/vex/` is authored declaratively with zero manual byte-offset math.
- All UI specs and visual `*_look_spec.lua` tests pass identically.

---

### Milestone 6: Systematic, Bottom-Up Lua Elimination

**Objective:** Migrate the remaining Neovim Lua codebase into Vex in dependency-ring order (pure leaves first, entrypoints last), deleting `.lua` files cleanly as each ring completes.

| Wave | Scope | Why this order | Exit gate |
| --- | --- | --- | --- |
| **Wave A — Pure core & design tokens** | `lua/compact.lua`, `lua/core/utils/*`, `lua/core/text.lua`, `lua/ui/design/*`, `lua/ui/tone.lua`, `lua/ui/breath.lua`, `lua/ui/motion.lua`, `lua/ui/shimmer.lua`, `lua/ui/markup.lua`, `lua/ui/widgets.lua` | Pure logic, zero Neovim side effects; easy differential testing. | All unit specs pass; zero Lua callers broken; `vex check` + `vex fmt --check` green. |
| **Wave B — Core editor & system layer** | `lua/core/event.lua`, `lua/core/Timer.lua`, `lua/core/editor/*` (`Buffer`, `Window`, `keymap`, `buffers`, `lsp`), `lua/core/system/*` (`fs`, `process`, `shutdown`), `lua/core/schema/*` | Built directly on `vex/std/nvim.vex`; unlocks all higher layers without Lua↔Vex bridging. | Full `lua/core/**/*_spec.lua` passes; cold Neovim boot green. |
| **Wave C — Surfaces & UI subsystems** | `lua/surfaces/*`, `lua/ui/Lens.lua`, `lua/ui/hl.lua`, `lua/ui/guides.lua`, `lua/ui/notifier/*`, `lua/ui/markdown/*`, `lua/ui/pixel/*`, `lua/ui/anim/*` | Removes the `surfaces/` ↔ `vex` boundary completely; surfaces become native Vex hosts. | All `surfaces/*_spec.lua`, `ui/**/*_spec.lua`, and visual `*_look_spec.lua` pass. |
| **Wave D — Agent runtime, ACP, MCP & Agent UI** | `lua/acp/*`, `lua/agent/*`, `lua/nvim_mcp/*`, `lua/agent_ui/*`, `lua/sources/*`, `lua/features/*` | Largest domain; migrates cleanly once `core/`, `ui/`, and `surfaces/` are already native Vex. Port subpackage-by-subpackage (`acp` → `agent` → `nvim_mcp` → `agent_ui/session` → `agent_ui/transcript` → `agent_ui/composer` → `agent_ui/picker`). | Full 4,250+ test suite passes; live `:Agent` session + local `native` worker + `:checkhealth agent_ui` verified. |
| **Wave E — Config & thin bootstrap** | `lua/config/*` (remaining keymaps, autocmds, lazy, composer), `lua/ui/vex.lua`, `init.lua` | Shrinks `init.lua` to a < 30-line bootstrap shim that loads `dist/vex.ljbc` and calls `app.start()`. Retire `lua/architecture/*` (replaced by `vex check` + compiler rules) once no production `.lua` remains. | Only `init.lua` (bootstrap shim) + third-party plugin specs remain in Lua. Cold boot < 5 ms, `errmsg == ""`. |

---

## 5. Anti-Patterns to Avoid (Lessons Learned)

1. **Do not port trivial startup Lua (`options.lua`, `tone.lua`, `config/init.lua`) before shipping `vex check` / `vex lsp` and `vex/std/`.** Porting leaf config files gives minimal value while increasing rebuild risk and losing Lua tooling.
2. **Do not hide Lua inside `engine/src/vex/backend/runtime.zig`.** If a feature needs 50+ lines of Lua in `runtime.zig`, stop and add the missing Vex language capability (Milestone 3) instead.
3. **Do not skip child-Neovim tests.** `vusted` runs with `scripts/test_helper.lua`, which installs the Vex loader automatically — but `init.lua` cold boots and `Terminal.open` visual specs (`-u NONE`) do not. Always test both.
4. **Do not rely on `vex._bundle` being warm in tests.** Always test `vex.install_loader()` from a cold state (`vex._bundle = nil`, `package.loaded['vim.fs'] = nil`) to catch loader re-entrancy bugs immediately.
5. **Do not commit without regenerating `.ljproto` when `runtime.zig` changes** (`cd engine && zig run src/vex/regen_runtime.zig`) — until Milestone 4 deletes `host.ljproto` and `views.ljproto` permanently.
6. **Keep commits small and independently revertible.** One cohesive slice per commit (one compiler feature, one stdlib module, or one Wave subpackage), with all Rule 0 gates green before moving on.
