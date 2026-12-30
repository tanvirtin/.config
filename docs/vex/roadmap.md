# Vex End-to-End Roadmap & Execution Playbook

> **Audience:** Engineering agents and contributors executing Vex, `engine/`, and `editor/` work.
> **Related docs:** [spec.md](spec.md) · [grammar.md](grammar.md) · [correctness-plan.md](correctness-plan.md) · [perf-plan.md](perf-plan.md) · [benchmarks.md](benchmarks.md) · [testing-research.md](testing-research.md)

## Quick Status Dashboard

| Milestone | Status | Summary |
| --- | --- | --- |
| **M1: Bulletproof Boot & Atomic Builds** | **DONE** | Atomic bundle writes (`createFileAtomic`), re-entrancy-safe `vex._loading` loader, stale-bundle warning after `VimEnter`, `vex_boot.lua`. |
| **M2: Vex Developer Tooling** | **DONE** | `vex check [--json]`, `vex fmt [--check]`, `vex lsp`, contextual struct field names, pre-commit & Makefile integration. |
| **M2.5: 3-Layer Repo & Namespace Reorg** | **DONE** | `editor/` at repo root, `engine/src/{foundation,raster,schemalang,tin,vex}`, `engine/tests/{architecture,schemalang,tin,vex,yaml}`, `lower.zig` split into 5 files, `bench-startup` gate, `docs/pact*` purged. |
| **M2.6: Compiler Refactor, Shared `foundation/` & Hardening** | **DONE** | Consolidated `engine/{src/{foundation,lang/{yaml,schema,vex},gfx,tin},tests,bench}` + `zig build bench`, shared `foundation/{source,diagnostic,intern}.zig`, `ir_walk.zig`, `ir_verify.zig`, `nvim_bridge` freeze + `<=1,400` LOC ratchets, split `parser.zig`/`ljbc.zig`, parser recovery + `.invalid` poison nodes, shared `checker.zig` (`InternPool`) + upgraded `vex lsp`, 7-layer hardening bar (`hardening.zig` + 24 diagnostics). |
| **M3: Language Capabilities for Self-Hosted Runtime** | **DONE** | Struct field defaults, direct `extern "vim.*"` bindings, extern colon methods (`fn UvTimer.start`), zero-cost static methods on `struct`/`opaque`, scoped `try ... catch` via native `pcall`, callbacks across `extern`, and M3 exit prototype in `editor/hosts/nvim/api.vex` (zero `nvim_bridge`/`host.ljproto`). |
| **M4: Self-Host Runtime in Vex & Gut `runtime.zig`** | **DONE** | `nvim_bridge`, `host.ljproto`, and `views.ljproto` deleted; `runtime.zig` gutted to `338` embedded Lua lines (ratchet `<= 350`). Neovim mounting quarantined in `editor/hosts/nvim/{api,buffer,window,pane,host,view}.vex`; portable `editor/std/{layout,host,primitives}.vex` enforced host-agnostic by `zig build architecture`. `append5000 = 41.45 µs`, `load+init = 0.41 ms`, `statusline = 0.658 µs` (0 NYI). |
| **M4.5: Built-in Test Framework (`test` + `vex test`)** | **DONE** | Top-level colocated `test "..."` blocks (0-byte stripped in production including test-only `use`), `editor/std/test.vex` (pure host-agnostic `eq`/`ne`/`ok`/`err`/`fail` with `.vex:line` diffs), `vex test` CLI with automatic pure (`luajit`) vs. host (`nvim`) routing & clean per-test teardown, Tree-sitter updated (`55/55` files), wired into `make test`. |
| **M5: Async, Reactive Data, Keyed Stores & Verification** | **DONE** | Async externs, keyed stores, reactive derives, queued actions, Zig worker wakeups, protocol BFS and `--rattle 500`. [InfoLens](../../editor/hosts/nvim/info_lens.vex) runs concurrent LSP hover and references with a shared deadline. |
| **M6: Agentic UI, Native Markdown, JSON, Generics & Sandbox** | **PENDING** | Native Zig streaming Markdown (`engine/src/lang/markdown/` + `<markdown>`), `Json` + `json.decode<T>`, semantic `std/ui` + `<Flex>` tokens, `for ... key` O(1) tail updates, slots & user generics (`Picker<T>`), `editor/std/anim.vex`, and `vex --sandbox` for on-the-fly agent UIs. |
| **M7: Bottom-Up Lua Elimination (Waves A–E)** | **PENDING** | Migrate remaining first-party Lua into `editor/` ring-by-ring, port `*_spec.lua` to `vex test`, shrink `init.lua` to `< 30`-line Neovim host bootstrap shim. |
| **M8: Zero-Plugin Pure Vex Editor (Retire `lazy.nvim`)** | **PENDING** | Replace all 14 third-party Neovim plugins with first-party Vex + Zig + `tin` recipes (Theme, Statusline, Tabline, LSP/Treesitter/Tools, Format/Lint, Picker, Explorer, Which-Key, VGit + `libgit2`, Completion + Zig fuzzy ranker) and delete `lazy.nvim`. |

---

## 1. Grand Vision, Generic-by-Design Architecture & Locked Non-Goals

### The Grand Vision: Vex Is a Generic, Host-Agnostic Agentic UI Language

**Core thesis:** Vex is **not** a Neovim plugin DSL. Vex is a **generic, host-agnostic, agent-native UI language** compiled by a single Zig 0.17 engine (`engine/`):
- **Unified reactive + visual + document core:** Reactive keyed stores + `async`/`await` workflows + first-class typed `Json` + native Zig streaming `<markdown>` + `<svg>` graphics + one minimal Flex layout model + closed semantic UI tokens + compile-time `--sandbox` for safe, ephemeral agent-generated UIs.
- **Built for both humans and LLMs:** Strictly fewer tokens, fewer footguns, and faster feedback (`vex check --json`, `vex fmt`, `vex test`, `< 5 ms` sandboxed compilation) than HTML + CSS + React + TypeScript, so agents can both maintain complex applications and generate rich custom UIs on the fly.
- **Neovim (`hosts/nvim/`) is our active host for now — while the language stays generic by design.** Do **not** detour into building alternate hosts before M1–M8 are complete on Neovim. Proving Vex by building the **entire editor itself in Vex with zero third-party plugins** on top of Neovim keeps the language fast, real, and battle-tested, while strict `std/` vs. `hosts/nvim/` isolation preserves clean portability to:
  1. **Neovim (`hosts/nvim/` via `--emit ljbc`)** — Active Host Target #1 (pure C text-buffer / Tree-sitter / LSP kernel + `< 30`-line `init.lua` shim; zero `lazy.nvim`, zero third-party plugins).
  2. **Long-term (post-M8):** Replacing Neovim with our own native Zig host library (`hosts/native/` / `hosts/tui/` / `hosts/wasm/`) — moving the entire Vex editor over without rewriting the language, `std/`, or UI.

### Generic-by-Design Rules (Read Before Implementing M4–M7)

Every executing agent must guard the boundary between the **generic language/platform** and **Target #1 (Neovim)**:

1. **Core language & compiler (`engine/src/lang/vex/`) stay host- and domain-agnostic:**
   - Language constructs (`store`, `derive`, `async`/`await`, `test`, `invariant`, `Json`, `<markdown>`, `<svg>`, `<Flex>`/`<Row>`/`<Col>`, `--sandbox`) must not bake in Neovim or text-editor assumptions.
   - Treat Neovim (`vim.*`) and editor state (`editor.*`) as **pluggable host capabilities**, never as the only host model Vex understands.
2. **Hard boundary between `std/` (100% portable) and `hosts/<target>/` (host-specific):**
   - `std/` (`std/layout`, `std/ui`, `std/json`, `std/str`, `std/list`, `std/anim`, `std/test`) must contain **zero `vim.*` externs and zero Neovim lifecycle concepts** (`WinClosed`, `BufWipeout`, `statusline`, extmarks, buffer handles).
   - All Neovim-specific mounting, buffer patching, extmarks, window management, autocmds, keymaps, and statusline wiring belong strictly inside **`editor/hosts/nvim/`** (and future `hosts/tui/`, `hosts/wasm/` implement the same host driver interface).
   - *Immediate hygiene note for M4 → M4.5:* `editor/std/view.vex` currently imports `../hosts/nvim/buffer` and contains Neovim window/autocmd/statusline wiring as a stepping stone out of `runtime.zig`. Once M4c is green, move Neovim view/host mounting into `editor/hosts/nvim/` (e.g. `hosts/nvim/view.vex`, `hosts/nvim/host.vex`) so `editor/std/` has **zero** imports from `hosts/` (enforce this boundary in `zig build architecture` / `vex check`).
3. **Host-agnostic native engines (`engine/src/lang/markdown/`, `engine/src/gfx/`):**
   - `lang/markdown/` produces pure semantic blocks/inline runs/code spans/tables/links with **zero Neovim/extmark types**; `hosts/nvim/` projects those to buffer lines + extmarks, while `gfx/tui` and future `hosts/wasm/` consume the exact same block stream.
   - `std/layout.vex` computes abstract layout geometry (`{ row, col, width, height }` / `{ x, y, w, h }`) independent of Neovim windows.
   - `std/ui.vex` uses semantic tokens (`tone`, `surface`, `weight`) rather than `winhl` strings or hardcoded hex colors, so every host maps tokens to its native theme.
4. **Domain-agnostic Agentic UI primitives (M5–M6):**
   - Design `Async<T>`, keyed stores (`store SessionStore(id: Text)`), `Json`, `<markdown streaming>`, `for ... key`, and `vex --sandbox` for *any* interactive or agent-driven UI (chat, diffs, dashboards, inspectors, forms, tools), not just Neovim popups.

### Three-Layer Repository Layout

| Layer | Location | Language | Owns |
| --- | --- | --- | --- |
| **Layer 1: Native Engine** | `engine/` | **Zig 0.17** | Compilers & parsers (`lang/vex`, `lang/markdown`, `lang/yaml`, `lang/schema`), shared `foundation/` (`source`, `diagnostic`, `intern`, `platform`), native rendering (`gfx/raster`, `gfx/tui`), C-ABI FFI (future `libtin_git`), and `tin` CLI. |
| **Layer 2: Portable App & Stdlib (Target #1: `editor/`)** | `editor/` | **Vex** (`.vex`) | Portable host-agnostic stdlib (`std/`), semantic UI kit (`ui/`), surfaces (`surfaces/`), agent workbench (`agent_ui/`), app modules (`plugins/`), and isolated target adapters (`hosts/nvim/`, future `hosts/tui/`, `hosts/wasm/`), compiled to `editor/dist/vex.ljbc`. |
| **Layer 3: Environment & Host Shims** | `environment/` | **YAML + thin Lua** | Workstation recipes, binaries, skills, plus `environment/config/nvim/` acting strictly as the Neovim host adapter (`init.lua`, `ftdetect/`, `queries/`, `treesitter/`, `Makefile`, shrinking legacy `lua/`). |

### Locked Architectural Decisions (Do Not Re-Litigate)
1. **Keep the compiler in Zig 0.17.** Do **not** self-host the `vex` compiler in Vex. Vex writes 100% of its own runtime, stdlib, tests, and applications (`editor/` and future targets); Zig owns native compilation, formatting, LSP, Markdown, YAML, rasterization, and background OS worker threads.
2. **Never hide Lua inside Zig strings.** Replacing Lua means writing logic in `.vex`, *not* moving `.lua` files into multiline strings in `engine/src/lang/vex/backend/runtime.zig`. `core.ljproto` stays strictly `< 300` LOC of irreducible VM/store/index intrinsics.
3. **Keep core Vex and `std/` host-agnostic.** Only `hosts/nvim/` may reference `vim.*`. Everything in `std/`, `ui/`, `surfaces/`, `agent_ui/`, and `plugins/` programs against portable contracts (`std/ui`, `std/layout`, host interfaces) so new hosts (`hosts/tui/`, `hosts/wasm/`) plug in without rewriting app code.
4. **Minimal keyword discipline:**
   - Do **not** embed a GraphQL-like query language.
   - Do **not** add `mutation`, `policy`, `optimistic`, `resource`, `debounce`, `cache`, `describe`, `it`, or `expect` keywords.
   - Use the clean 2×2 `store` matrix (`derive` / `async derive` for reads; `fn` / `async fn` for writes) with named options (`(debounce: 30, cache: 32)`), plus `test` and `invariant`.
5. **No `--emit lean` backend and no generic Zig IR model-checker VM.** Verify real compiled bytecode with `invariant`, one small runtime-protocol BFS test, and deterministic schedule rattling over `ljbc`.
6. **Share compiler plumbing in `foundation/`, never lexers/parsers/ASTs.** `yaml`, `schema`, `markdown`, and `vex` share `foundation/{source,diagnostic,intern}.zig`, while keeping language-specific lexers, parsers, and ASTs completely decoupled.

---

## 2. Rule 0: Non-Negotiable Safety Gates (Run Before Every Commit)

1. **Cold headless Neovim startup gate:**
   ```sh
   nvim --headless \
     -c 'lua assert(vim.v.errmsg == "", vim.v.errmsg); assert(vim.g.mapleader == ","); assert(vim.o.tabstop == 2)' \
     -c 'qa!'
   ```
2. **Startup latency regression gate (whenever touching `init.lua`, `vex.lua`, bundle loading, or `hosts/nvim/`):**
   ```sh
   make -C environment/config/nvim bench-startup STARTUP_ARGS="--output /tmp/before.json"
   # ... make changes ...
   make -C environment/config/nvim bench-startup STARTUP_ARGS="--baseline /tmp/before.json"
   ```
   A median regression over 10% fails the gate (2 warmups + 20 measured boots per mode).
3. **All five verification suites must pass:**
   - Zig engine & compiler: `cd engine && zig fmt --check src tests build.zig && zig build && zig build test-unit && zig build architecture`
   - Vex conformance, differential (`ljbc` × `nvim` × `JIT on/off`) & boot suite: `cd engine && zig build test-vex`
   - Vex bundle build + tree-sitter highlight verification: `make -C environment/config/nvim vex && nvim --headless -u NONE -l engine/tests/lang/vex/bundle_verify.lua editor/dist/vex.ljbc editor environment/config/nvim`
   - Lint, format & architecture: `make -C environment/config/nvim check && make -C environment/config/nvim architecture`
   - Full Neovim test suite (including child-`nvim` visual specs): `make -C environment/config/nvim test`
4. **Never delete a `.lua` file before its `.vex` replacement compiles, passes cold boot, and passes all child-`nvim` (`-u NONE`) specs** (`lua/agent_ui/sim/*_spec.lua`, `picker_scene.lua`, `scripts/test_helper.lua`).
5. **Re-entrancy-safe loader:** Keep `vex._loading` guarded in `lua/ui/vex.lua` so lazy `require('vim.fs')` / `require('vim._system')` inside bundle loading never recurse.
6. **Lua controllers take precedence for `require()` when a Vex view shares their name.** Use `vex.get_module()` for bundled views; `config.*` resolves through `hosts.nvim.*`.
7. **Commit hygiene:** One cohesive, independently revertible slice per commit. Follow `AGENTS.md`, `tin-engineering`, and `zig` skills (no AI co-author trailers, no explanatory prose comments in Lua, max 2 Lua return values).

---

## 3. Current Implementation Notes (Completed M1, M2, M2.5 & Partial M3)

- **Atomic builds & boot safety (M1):** `vex` writes bundles via `createFileAtomic`. On failed rebuild, `lua/ui/vex.lua` keeps the previous bundle, records the diagnostic, and notifies via `core.console.notify` after `VimEnter`. Covered by [engine/tests/vex/vex_boot.lua](../../engine/tests/vex/vex_boot.lua).
- **Tooling (M2):**
  - `engine/zig-out/bin/vex check --root editor [--json]` — resolves imports and typechecks without emitting bytecode; JSON array items have `{ path, line, col, severity, message }` (1-based). Wired into `make check` and `.githooks/pre-commit`.
  - `engine/zig-out/bin/vex fmt [--check] --root editor` — token-preserving formatter sorting consecutive single-line imports. Wired into `make format`, `make format-check`, `make check`.
  - `engine/zig-out/bin/vex lsp` — attached automatically by Neovim for `filetype=vex`; supports diagnostics, document symbols, formatting, and top-level/direct-import/direct-local/direct-field hover & definition. *(Nested scopes and chained member lookup are completed in M2.6.)*
  - Contextual struct field names (`event`, `key`, `state`, etc.) supported in declarations, literals, and member access.
- **3-layer repo reorg (M2.5):** `editor/` lives at repo root (`editor/dist/vex.ljbc`, `editor/{std,hosts/nvim,ui,surfaces,agent_ui,plugins}`); `engine/src/` is organized into `{foundation,raster,schemalang,tin,vex}`; `engine/tests/` into `{architecture,schemalang,tin,vex,yaml}`; `lower.zig` split into `lower.zig`, `lower_expr.zig`, `lower_stmt.zig`, `lower_store.zig`, `lower_svg.zig`; `docs/pact*` deleted.
- **Partial M3 already landed:** Struct default field values (`field: T = default`) apply to omitted fields in struct literals; explicit `none` overrides a default and omits the key from the Lua table.

---

## 4. Detailed Execution Plan (Execute Strictly in Order)

> **Important:** Pause porting legacy `.lua` files (Milestone 7) until **Milestones 2.6, 3, 4, and 4.5** are complete. Porting leaf Lua modules early forces throwaway shims in `runtime.zig` and double rewrites.

---

### Milestone 2.6: Compiler Refactor, Shared `foundation/` Plumbing & Hardening Pass

**Objective:** Eliminate the 9 audited structural flaws in `engine/src/` *before* adding new language features in M3–M6, and establish the 7-layer compiler testing bar.

#### Audited Flaws & Exact Fixes

| # | Flaw & Evidence | Concrete Fix |
| --- | --- | --- |
| **1** | **Duplicated compiler plumbing across `yaml`, `schemalang`, and `vex`:** `vex/span.zig` uses O(N) `locate()`, `schemalang/diagnostic.zig` uses byte-only `Span`, `foundation/lib/yaml/token.zig` has its own `SourceMap`, `vex` and `schemalang` define separate `Diagnostic`/`Severity` types, and `yaml` returns bare `error.InvalidYaml`. | Create `engine/src/foundation/lib/{source.zig,diagnostic.zig,intern.zig}` and adopt them across `yaml`, `schemalang`, and `vex` (keeping lexers/parsers/ASTs completely separate). |
| **2** | **12+ copy-pasted full-IR switches:** `optimizer.zig` has 9 separate `switch (s.kind)` / `switch (e.kind)` walkers; `runtime.zig`, `ljbc.zig`, and `nvim.zig` duplicate them. | Add `engine/src/vex/ir_walk.zig` (~80-line Zig `comptime` visitor + rewriter) and migrate read-only and single-node passes in `optimizer.zig` and `runtime.zig`. |
| **3** | **No IR structural verifier between passes** (`lower` → `optimizer` → `ljbc`/`nvim`). | Add `engine/src/vex/ir_verify.zig` (~150 LOC) run in debug/test builds after `lower` and after `optimizer`. |
| **4** | **`runtime.zig` is 2,755 LOC of untyped Lua-in-Zig + ad-hoc `nvim_bridge` shims** (`set_opt_*`, `buf_get_option`, `str_trim`, `resolve_ease`) + manual `.ljproto` regeneration. | Freeze `nvim_bridge` immediately via an architecture ratchet in `engine/tests/architecture/rules.zig`; enforce `.ljproto` Wyhash freshness in `zig build test-unit`. |
| **5** | **Remaining single-file compiler monoliths:** `parser.zig` (2,261 LOC), `ljbc.zig` (1,819 LOC), `nvim.zig` (1,267 LOC), `lower_expr.zig` (1,328 LOC). | Split `parser.zig` → `{parser.zig, parser_expr.zig, parser_svg.zig}` and `ljbc.zig` → `{ljbc.zig, ljbc_expr.zig, ljbc_host.zig}`; add per-file LOC ratchets in `engine/tests/architecture/rules.zig`. |
| **6** | **Bail-on-first-error parsing & checking:** `parser.zig` and `compiler.zig:parseSource` abort on the first error, blinding `vex check` and `vex lsp` mid-edit. | Add `.invalid` poison AST/type sentinel nodes and synchronize at `;`, `}`, and top-level keywords so multiple diagnostics are collected in one pass. |
| **7** | **Typechecking & name resolution coupled to IR lowering:** `lsp.zig` re-walks raw AST and misses nested scopes and chained member access (`a.b.c`). | Extract shared `resolve` + `checker` symbol/type side-tables consumed by `vex check`, `vex lsp`, and `lower`. |
| **8** | **Uninterned `[]const u8` compares + scattered `*Expr` pointers:** Repeated `std.mem.eql` across `lower_*`, `optimizer`, `ljbc`, `lsp`; awkward LSP side-table indexing. | Adopt `foundation.intern.InternPool` (`SymId = enum(u32) { _ }`) for identifiers/fields/types and assign dense `u32` node IDs (`ExprId`, `StmtId`) for `checker`/`lsp` side-tables. |
| **9** | **Hardening & regression coverage gaps:** Need formatter idempotence, malformed-input fuzzing, diagnostic snapshots, structural bytecode checks, and cursor-marker LSP tests. | Implement the 7-layer Compiler Testing Bar below inside `zig build test-unit` and `zig build test-vex`. |

#### Granular Commit Sequence for Milestone 2.6

1. **Commit 2.6a — Shared `foundation/lib/{source,diagnostic,intern}.zig`:**
   - `source.zig`: `Span { file_id: u32 = 0, start: u32, end: u32 }`, `Span.join`, `Span.slice`, `Location { line: u32, col: u32 }`, `LineIndex` (precomputes newline byte offsets once; `locate(offset)` via `std.sort.upperBound` in O(log N)), and `SourceMap` (moved from `foundation/lib/yaml/token.zig`, preserving byte-accurate unescape mapping).
   - `diagnostic.zig`: `Severity = enum { err, warn, hint }`, `Related`, `Suggestion`, `Diagnostic { severity, span, code, message, related, suggestions }`, `Bag` (owned messages, `hasErrors`, `addError`, `addErrorFmt`), `formatText` (`path:line:col: severity: message`), and `formatJson` (1-based line/col JSON array).
   - `intern.zig`: `SymId = enum(u32) { _ }`, `InternPool` (arena-backed `StringHashMapUnmanaged(SymId)` + `ArrayListUnmanaged([]const u8)`, O(1) `intern(text)` and `get(id)`).
   - Update `foundation/root.zig`, `foundation/lib/yaml/`, `schemalang/diagnostic.zig`, and `vex/{span,diagnostic}.zig` to re-export/consume these shared modules. Add unit tests for `LineIndex`, `SourceMap`, `Bag`, and `InternPool` under `std.testing.allocator`.
2. **Commit 2.6b — `ir_verify.zig` and `ir_walk.zig`:**
   - Create `engine/src/vex/ir_verify.zig`: verify every `TypeId < mod.types.len`, every `func_id < mod.functions.len`, every `local_id` in frame bounds, every `store_id`/`extern_id`/`struct_id`/`enum_id` in bounds, acyclic `derive` dependencies, and `captures_loop_var` consistency. Call from `compiler.zig` when `builtin.is_test or builtin.mode == .Debug`.
   - Create `engine/src/vex/ir_walk.zig`: `comptime` generic `walkStmts(ctx, stmts)` / `walkExpr(ctx, expr)` and `rewriteStmts(a, ctx, stmts)` / `rewriteExpr(a, ctx, expr)`.
   - Refactor `optimizer.zig` (`markCaptured*`, `hoistAction*`, `cseEditorReadsAndFormat`, `updateForListCaptures`) and `runtime.zig` (`stmtsUseEditor`/`exprUsesEditor`) to use `ir_walk.zig`, deleting the duplicated switches.
   - Update `vexRing` in `engine/tests/architecture/rules.zig` (`ir_verify.zig`, `ir_walk.zig` → Ring 2).
3. **Commit 2.6c — Architecture ratchets & `nvim_bridge` freeze:**
   - In `engine/tests/architecture/rules.zig`:
     - Add a per-file LOC ratchet for `engine/src/vex/**/*.zig` (target cap `<= 1,400` LOC for new/split files; explicit allowlist for existing files with current counts so they can only go down).
     - Freeze `nvim_bridge` field count in `engine/src/vex/backend/runtime.zig` at its current count (fail `zig build architecture` if any new ad-hoc `extern "nvim"` shim is added).
     - Cap embedded Lua lines in `runtime.zig` at current count (ratcheted down to `<= 350` in M4).
   - Ensure `zig build test-unit` verifies `core.ljproto`, `views.ljproto`, and `host.ljproto` Wyhash fingerprints match `runtime.zig` helper sources.
4. **Commit 2.6d — Split `parser.zig` and `ljbc.zig`:**
   - Split `engine/src/vex/parser.zig` (2,261 LOC) into `parser.zig` (driver, declarations, statements, stores, views), `parser_expr.zig` (Pratt expressions, types, patterns), and `parser_svg.zig` (JSX/SVG elements, attributes, text interpolation, slots).
   - Split `engine/src/vex/backend/ljbc.zig` (1,819 LOC) into `ljbc.zig` (module/bundle driver, prototypes, statements), `ljbc_expr.zig` (expression & operator bytecode emission), and `ljbc_host.zig` (store/view/host manifest emission & `.ljproto` linking).
   - Lower the LOC ratchets in `engine/tests/architecture/rules.zig` immediately in the same commit.
5. **Commit 2.6e — Parser error recovery & poison nodes:**
   - Add `.invalid` variants to `ast.Expr.Kind`, `ast.Stmt.Kind`, and `types.Type` (so poison values never cascade secondary type errors).
   - Add `synchronize()` in `parser.zig` (skip to next `;`, newline-terminated statement boundary, `}`, or top-level declaration keyword: `export`, `fn`, `struct`, `enum`, `const`, `store`, `view`, `popup`, `panel`, `statusline`, `extern`, `use`).
   - Remove early-abort in `compiler.zig:parseSource` so `vex check` and `vex lsp` report all parse + type errors in one pass.
6. **Commit 2.6f — Shared `checker` side-table, `SymId` interning & upgraded `vex lsp`:**
   - Extract `checker.zig` (or `SemanticInfo` side-table keyed by dense `ExprId`/`StmtId` + `SymId`) recording resolved symbol definitions, expression types, scope tree, and member field/method targets.
   - Make `vex check` and `vex lsp` run `parser` → `checker` directly (no IR lowering required).
   - Upgrade `engine/src/vex/lsp.zig` to use `SemanticInfo` for:
     - nested block / `if let` / `for` / `match` arm local variable hover & go-to-definition,
     - chained member access (`a.b.c`, `Store.field`, `Store.action`, `module.fn`) hover & go-to-definition,
     - live diagnostics on partially broken buffers using poison recovery.
7. **Commit 2.6g — 7-Layer Compiler Testing Bar:**
   Implement all 7 production-compiler test layers in `engine/tests/vex/` (wired into `zig build test-unit` and `zig build test-vex`):
   1. **Dual-mode differential + negative type tests (Luau/TS/Elm):** Every feature tested on `ljbc` × `nvim` × `JIT on` × `JIT off` (explicit value, type, arity, `nil`/`false`) **plus** compile-fail negative fixtures for immutability, exhaustive `match`, strict `Bool`, `T?` narrowing, `view` mutating `store`.
   2. **Reviewed diagnostic snapshots (`rustc` UI tests):** Golden snapshot fixtures in `engine/tests/vex/fixtures/diagnostics/` pinning exact `path:line:col`, token, and error message (normalized paths; never auto-blessed in CI).
   3. **Revision-sequence & allocator-leak tests (Zig `test/cases`):** `valid v1 → broken v2 → repaired v3` reload sequences vs. clean boot; run `lexer`, `parser`, `checker`, `lower`, `fmt`, `lsp` under `std.testing.allocator` asserting **0 leaks on both success and error paths**.
   4. **Structural bytecode/IR checks (LLVM `FileCheck` / Go `asmcheck`):** Assert pure modules emit `0` runtime protos, `const` captures set `UV_IMMUTABLE`, hoisted loop actions emit `0` `FNEW` inside `FORL`, dead `UCLO` omitted — without pinning register numbers.
   5. **Formatter idempotence & semantic equivalence (`zig fmt` / `gofmt`):** For every fixture and every `.vex` file in `editor/`, assert `fmt(fmt(src)) == fmt(src)` and identical compiled behavior before/after formatting.
   6. **Malformed-input crash/hang/leak fuzzing (Go / `libFuzzer`):** Seeded fuzz tests over `lexer`, `parser`, `fmt`, and `lsp` with truncated, deeply nested, invalid UTF-8, and random token streams asserting **0 panics, 0 infinite loops, 0 leaks**, saving shrunk reproducers on failure.
   7. **In-process cursor-marker LSP tests (`rust-analyzer` / `zls`):** Marker fixtures (`foo.|bar`, expected hover/def/diagnostics) testing broken buffers, nested scopes, chained members, and incremental edits directly inside `zig build test-unit`.
8. **Commit 2.6h (Additive) — Engine Source, Test & Benchmark Consolidation (`src/`, `tests/`, `bench/`, `build.zig`):**
   Once commits `2.6a`–`2.6g` are landed, flatten `foundation/lib/`, unify split `raster`, de-stutter `engine/tests/`, and promote engine benchmarks to `engine/bench/` wired into `zig build bench`:
   ```text
   engine/
   ├── build.zig
   ├── src/
   │   ├── foundation/         # Flat base layer (drop extra `lib/` nesting)
   │   │   ├── root.zig
   │   │   ├── source.zig      # Span, LineIndex, SourceMap
   │   │   ├── diagnostic.zig  # Unified Severity, Diagnostic, Bag, text/JSON
   │   │   ├── intern.zig      # InternPool, SymId
   │   │   ├── fs.zig, process.zig, output.zig, runtime.zig, template.zig, utils.zig
   │   │   └── platform/       # darwin.zig, linux.zig, platform.zig
   │   ├── lang/               # All parsed/compiled languages side-by-side
   │   │   ├── yaml/           # YAML 1.2 scanner, parser, composer, tree, decode
   │   │   ├── schema/         # Schemalang + sublang/expression + builtin schemas/
   │   │   └── vex/            # Vex (+ SVG/JSX) compiler, optimizer, backends, fmt, lsp, main.zig
   │   ├── gfx/                # Native rendering engines (unify split raster!)
   │   │   ├── raster/         # bitmap.zig, paint.zig, ffi.zig
   │   │   └── tui.zig         # Terminal frame buffer
   │   └── tin/                # Workstation CLI (core/, commands/, router.zig, main.zig)
   ├── bench/                  # Dedicated engine benchmarks (wired to `zig build bench`)
   │   └── vex/
   │       ├── runner.lua      # (was tests/vex/vex_bench.lua)
   │       └── workload.vex    # (was tests/vex/bench/workload.vex)
   └── tests/                  # Zero stuttering prefixes; mirrors engine/src/
       ├── architecture/       # check.zig, project.zig, rules.zig
       ├── lang/
       │   ├── yaml/           # fixture.zig, one.zig, suite.zig, suite_test.zig, revision.txt
       │   ├── schema/         # expression_suite.yml
       │   └── vex/            # conformance.zig, generate.zig, hardening.zig, boot.lua,
       │       └── fixtures/   # bundle_verify.lua, differential.lua, driver.lua, hosts.lua
       │                       # fixtures/{behavior,bytecode,compile_errors,diagnostics,hosts,reactivity}/
       └── tin/                # test.sh, installer.sh, lock.sh, package_smoke.sh, workstation.sh, lib.sh
   ```
   - **Architecture DAG (`engine/tests/architecture/{project,rules}.zig`):**
     - `foundation` depends on nothing above it.
     - `lang/yaml`, `lang/schema` (may import `lang/yaml`), `lang/vex`, and `gfx/{raster,tui}` sit above `foundation` and stay decoupled from `tin` (`lang/vex` stays decoupled from `lang/schema`).
     - `tin` sits at the top consuming `foundation`, `lang/yaml`, and `lang/schema`.
   - **`engine/build.zig` step cleanup:**
     - Deduplicate redundant standalone unit test targets already covered by their owning module tests (`yaml`, `raster/bitmap`, `raster/paint`, `tui`).
     - Add `zig build bench` (runs `engine/bench/vex/runner.lua` with optional `-Dstrict-jit=true`, and tracks compile latency over `editor/`).
     - Clarify test step boundaries: `zig build test-unit` (fast pure Zig + hardening, zero Neovim dependency), `zig build architecture`, `zig build test-vex` (full conformance + boot + differential + hosts via headless `nvim`), `zig build test-yaml -- <corpus>`, and make `zig build test` either include `test-vex` or explicitly document what requires Neovim (no misleading step descriptions).
   - **Fixture hygiene:** Keep new Vex differential/conformance cases as standalone `.vex` files under `tests/lang/vex/fixtures/` instead of adding more inline Vex strings to `differential.lua` (currently 47.5 KB), so `vex check`, `vex fmt`, `vex lsp`, and tree-sitter cover every fixture automatically.

**Milestone 2.6 Exit Gate:**
- All 9 flaws resolved; `foundation/{source,diagnostic,intern}.zig` shared across `lang/yaml`, `lang/schema`, and `lang/vex`; `ir_verify` and `ir_walk` active; `parser.zig` and `ljbc.zig` split; `nvim_bridge` frozen; all 7 test layers green.
- `engine/{src,tests,bench}/` consolidated into the layout above with zero stuttering test prefixes, deduplicated `build.zig` steps, and working `zig build bench`.
- All Rule 0 suites + `make -C environment/config/nvim bench-startup` pass.

---

### Milestone 3: Language Capabilities for a Self-Hosted Runtime

**Objective:** Close the remaining language gaps that prevent `writeViews` and `writeHost` in `runtime.zig` from being written in `.vex`. *(Note: struct field defaults are already DONE.)*

1. **Zero-cost direct `extern` lowering for Lua/Neovim namespaces (`extern "vim.api"`, `extern "vim.uv"`, `extern "vim.keymap"`, `extern "vim.fn"`):**
   - Lower `extern trusted "vim.api" { fn nvim_buf_set_lines(...) }` (or trusted stdlib externs) to direct cached local/upvalue calls without `_RT.extern_call` wrapper tables or per-call schema checks on hot paths.
   - Support method-style colon calls on opaque LuaJIT userdata/tables where required by `vim.uv` timers/handles (e.g. `extern "vim.uv"` handle methods or `self`-receiver extern syntax `fn start(self: UvTimer, ...)` lowered to `timer:start(...)`).
   - Support global table read/write helpers cleanly via `vim.api.nvim_set_option_value`, `vim.api.nvim_set_var`, `vim.api.nvim_get_option_value` so `set_opt_*` / `set_g_*` shims are unnecessary.
2. **First-class closures & callbacks across `extern` boundaries:**
   - Verify typed function values (`fn(A) -> R`) capturing `const` (immutable) and `let` (mutable handle/timer state) locals pass directly into `vim.api.nvim_create_autocmd`, `vim.keymap.set`, `uv_timer:start`, `vim.schedule`, `on_hit`, `on_close`.
   - Ensure `UCLO` emission and `ljbc` vs. `nvim` parity with 0 trace aborts or leaked upvalues.
3. **Scoped fallible calls (`try ... catch err { ... }` or `pcall` boundary):**
   - Support catching runtime errors from inherently racy host calls (`nvim_win_close`, `nvim_buf_delete`, `nvim_del_augroup_by_id`, `nvim_win_set_cursor`) directly in Vex without escaping to Lua `pcall`.
   - Keep `try` propagation (`try fallible_fn()`) working unchanged; add explicit catch form (`try expr catch err { ... }`) or `pcall`-backed stdlib wrapper.
4. **Zero-cost static methods on `struct` / `opaque` (optional sugar, zero metatables):**
   - Support `fn Handle.is_valid(self: Handle) -> Bool` (or `impl Handle { ... }`) callable as `handle.is_valid()`, statically resolved at compile time to direct function call `Handle$is_valid(handle)` — zero metatables, zero dynamic dispatch, 100% LuaJIT-traceable.

**Milestone 3 Exit Gate:**
- All features above have positive differential tests (`ljbc` × `nvim` × `JIT on/off`), negative compile-fail tests, and `ir_verify` passes.
- A working prototype in `editor/hosts/nvim/api.vex` opens a floating window, writes lines + extmarks, binds keymaps + `WinClosed` autocmd, runs a `vim.uv` timer, and tears down cleanly using **zero** `nvim_bridge` or `host.ljproto` helpers.

---

### Milestone 4: Self-Host the Runtime in Vex & Gut `runtime.zig`

**Objective:** Delete `writeViews`, `writeHost`, `nvim_bridge`, `views.ljproto`, and `host.ljproto` from `engine/src/vex/backend/`, replacing all ~2,400 lines of Lua-in-Zig with real, type-checked, linted, formatted `.vex` modules.

1. **Implement Neovim host adapter (`editor/hosts/nvim/`):**
   - `editor/hosts/nvim/api.vex` — complete typed bindings for `vim.api`, `vim.uv`, `vim.keymap`, `vim.fn`, `vim.diagnostic`, `vim.schedule`, `vim.in_fast_event`.
   - `editor/hosts/nvim/buffer.vex` — incremental prefix/suffix `patch_buffer`, dirty-range extmarks, viewport `nvim_set_decoration_provider` painting, highlight group cache.
   - `editor/hosts/nvim/window.vex` — floating/split/popup/lens window creation, sizing (`vw`/`vh`/constraints/anchoring), borders, footers, backdrop integration.
2. **Implement portable runtime (`editor/std/`):**
   - `editor/std/layout.vex` — pure, host-agnostic Flex/Box layout solver (`row`/`column`, `flex`, fixed/percent/`vw`/`vh`, `min`/`max`, `gap`, `pad`, anchoring, borders, `zindex`) computing `{ row, col, width, height }` rects for Neovim panes today and Zig TUI/WASM rects tomorrow.
   - `editor/std/host.vex` — `mount_plan`, `mount_panes`, pane tree mounting (delegating geometry to `std/layout.vex`), TTL timers, `get_lines`, `bind_keys`, `dispatch`, `update`, `unmount` / `WinClosed` / `BufWipeout` teardown.
   - `editor/std/view.vex` — statusline, popup, and panel activation, cross-chunk owner tokens, atomic reload staging, `<input debounce>` sync, `timer` reconciliation.
3. **Gut `engine/src/lang/vex/backend/runtime.zig`:**
   - Delete `nvim_bridge`, `hasNvimSymbol`, `writeViews`, `writeHost`, `views.ljproto`, and `host.ljproto`.
   - Keep ONLY the minimal VM kernel in `core.ljproto` (`load_extern`, `_check_val`, checked index trap, reactive store cell/bitmask/rollback primitives — **under 300 LOC**).
   - Tighten the `engine/tests/architecture/rules.zig` ratchet on `runtime.zig` embedded Lua lines to `<= 350`.
4. **Benchmark & verify:**
   - Run `cd engine && zig build bench` (runs `engine/bench/vex/runner.lua`) and record results in [benchmarks.md](benchmarks.md).
   - Performance gate: statusline `<= 0.65 µs` / `0 NYI`, 5,000-row append `<= 120 µs`, cold load `<= 0.5 ms`, `bench-startup` within `<= 10%`.

**Milestone 4 Exit Gate:**
- `views.ljproto` and `host.ljproto` deleted; `runtime.zig` embedded Lua `<= 350` lines enforced by `zig build architecture`.
- All Rule 0 suites + `vex_bench.lua` + `bench-startup` green.

---

### Milestone 4.5: Built-in Test Framework (`test` blocks + `vex test`)

**Objective:** Add first-class Zig/Cargo-style testing with **1 new keyword (`test`)** so `editor/` tests run natively in Vex with zero production bundle overhead, ready for Milestone 5's async schedule rattling and Milestone 7's `*_spec.lua` migration.

1. **Language & compiler support (`token.zig`, `ast.zig`, `parser.zig`, `lower.zig`, `compiler.zig`):**
   - Add top-level `test "<description>" { ... }` declaration (extended to `async test "<description>" { ... }` in M5).
   - **Strictly colocated (Zig-style, no separate `*_test.vex` / `*_spec.vex` files):** Tests live directly inside the `.vex` file they test, with direct access to private (non-exported) module `fn`s, `const`s, and `struct`s so internal helpers never need to be exported just for testing.
   - **Zero production bytes (including test-only imports):** `vex --bundle` omits all `test` declarations **and** strips any `use` imports referenced solely by `test` blocks (so `editor/std/test.vex` is never bundled into `editor/dist/vex.ljbc`, verified by a unit test comparing bundle byte size with/without `test` blocks).
   - Compile-time `__CALLSITE__` (or compiler-injected `file:line`) passed to assertion helpers so failures print exact `.vex:line` locations.
2. **Standard test library (`editor/std/test.vex`):**
   - `eq(expected, actual)` (structural deep equality with readable value diff), `ne`, `ok(cond, msg?)`, `err(res)`, `fail(msg)`.
   - `test.host()` — isolated host test harness providing clean buffers/windows/events and deterministic teardown after each test (restoring `vim.o.*`, closing windows/buffers/timers/autocmds, resetting stores so tests never leak state).
3. **`vex test` CLI subcommand (`engine/src/vex/main.zig`):**
   - `vex test [paths...] [--root <dir>] [--filter <substr>] [--pure] [--differential] [--rattle <N>]`
   - Discovers all `test "..."` blocks across the `.vex` modules under `--root` (or the given files).
   - **Automatic pure vs. host routing** via IR analysis (`needsHost` / `usesEditor` / `vim.*` externs):
     - Pure tests execute directly on `luajit` (no Neovim boot — thousands of tests in milliseconds).
     - Host tests execute in one isolated headless `nvim --headless -u NONE` runner with automatic per-test teardown.
   - Always compiles in dev/test mode so `extern` boundary checks and store `invariant`s (M5) run on every test.

**Milestone 4.5 Exit Gate:**
- `vex test editor/` discovers and runs colocated `test "..."` blocks with automatic pure (`luajit`) vs. host (`nvim`) routing, clean per-test teardown, and `.vex:line` diffs — with zero `*_test.vex` / `*_spec.vex` files.
- Production `editor/dist/vex.ljbc` is byte-for-byte unaffected by `test` blocks and test-only `std/test` imports.
- Initial `editor/std/` and `editor/ui/` tests live inline in their `.vex` modules and run via `vex test` (wired into `make test`).

---

### Milestone 5: Async Workflows, Reactive Data, Keyed Stores & Verification

**Objective:** Complete Vex as a full application language capable of powering VGit, LSP lenses, pickers, and ACP/agent streaming using **only `async`, `await`, and store `invariant`** (zero GraphQL, zero `mutation` keyword, zero Lean, zero third VM).

1. **`async fn` & `await` (lowered onto LuaJIT coroutines + `vim.async` / `vim.uv`):**
   - Add `async fn` declarations and `await expr` in lexer/parser/checker/IR/`ljbc`/`nvim`.
   - Lower onto LuaJIT coroutines (`coroutine.create`/`resume`/`yield`) integrated with Neovim's `vim.async` / `libuv` loop, automatically guarding editor resumptions with `vim.in_fast_event()` / `vim.schedule`.
   - Cooperative cancellation via `defer on_cancel { ... }` tied to the coroutine's cancellation token (deterministically kills superseded `git`/`rg` subprocesses or cancels Zig worker jobs).
2. **`async derive` on `store` + built-in `Async<T>` enum:**
   ```vex
   export enum Async<T> {
     idle,                          // disabled / optional key is none
     loading,                       // first fetch for this key, no cached data
     refreshing(value: T),          // revalidating while keeping previous value visible
     ready(value: T),               // fresh data
     failed(err: Error, prev: T?),  // failed, preserving last good value if any
   }
   ```
   ```vex
   async derive diff(path: selected_path, debounce: 30, cache: 32) -> DiffDoc {
     const proc = git.spawn_diff(repo, path)
     defer on_cancel { proc.kill() }
     return await proc.wait()
   }
   ```
   - **Auto-gating on `T?` keys:** Non-optional parameter bound to a `T?` source cancels in-flight work and settles in `.idle` when `none`.
   - **Monotonic generation guard:** Key change or `.invalidate()` increments `gen`, runs `on_cancel`, transitions `.ready(v)` → `.refreshing(v)`, and drops any late completion where `gen ~= current_gen`.
   - **Bounded LRU cache (`cache: N`, default `1`) & `keep_previous: Bool` (default `false`):** Prevents unbounded memory growth; `keep_previous: true` keeps cross-key previews visible in `.refreshing` during navigation.
   - **Lazy invalidation & deduplication:** `diff.invalidate()` / `diff.invalidate(key)` marks entries stale and only re-fetches immediately if subscribed; multiple views reading the same key share one fetch; `on unmount` cancels all active tasks.
3. **Store-owned `async fn` actions:**
   - Outside a `store`: plain concurrent coroutine.
   - Inside a `store`: reactive store action with:
     - Concurrency mode: `async fn` defaults to `drop`; `async(queue) fn` serializes FIFO (prevents `.git/index.lock` races in VGit); `async(latest) fn` cancels prior and runs newest.
     - Compiler-generated reactive metadata: `<action>.pending: Bool`, `<action>.error: Error?`, `<action>.reset()`.
     - Explicit optimistic updates via normal `state` writes before `await` + restore on error (`errdefer` / `if let err = ...`).
4. **Keyed store instances (`store DiffStore(repo: Text)`, `store SessionStore(id: Text)`):**
   - Each key gets isolated state, per-field subscriber bitmasks (`< 32` fields per cohesive store), and ref-counted `on mount` / `on unmount` teardown — eliminating "God Store" fan-out across concurrent sessions or repos.
5. **Zig async worker FFI pattern (`uv_async_t` wakeups):**
   - Document and test the standard C-ABI pattern for native Zig engines (e.g. future `libtin_git` wrapping `libgit2`) running work on Zig OS worker threads and resuming an `await`-ing Vex coroutine via `vim.uv.new_async`.
6. **Practical, zero-BS store verification:**
   - **`invariant "<label>" { <Bool expr> }` on `store`:** Checked after every store action and `async derive` commit in dev/test builds (trapping with exact `.vex:line` diagnostic); erased to 0 bytes in release builds.
   - **One targeted bounded BFS test (`engine/tests/vex/async_protocol_bfs.zig`, ~200 LOC):** Exhaustively checks Vex's shared `async derive` (2 mounts × 3 generations × out-of-order completions, cancel, duplicate delivery, unmount/reopen), `async(queue)`, and rollback protocol once so every store inherits the guarantee.
   - **Deterministic schedule rattling (`vex test --rattle <N>`):** Runs real compiled `ljbc` `async test`s under a seeded virtual async scheduler across 500+ seeds — adversarially reordering `await` completions, injecting errors at every `await`, firing duplicate triggers, and unmounting mid-flight while asserting every `store` `invariant` after every step and printing the failing seed + minimal trace.

**Milestone 5 Exit Gate:**
- Dual-backend conformance, runtime-protocol BFS, and `--rattle 500` tests green in `zig build test-vex` and `vex test`.
- One real async UI slice (`InfoLens` LSP hover+refs or a VGit diff/stage fixture) running end-to-end on `async derive` + `async(queue) fn` + `invariant` with zero manual generation counters or callback cleanup boilerplate.

---

### Milestone 6: Agentic UI, Native Zig Markdown, JSON, Token-Efficient UI & Sandbox

**Objective:** Make Vex **strictly more expressive and token-efficient than HTML + CSS / React** for Agentic UIs — adding a first-class native Zig streaming Markdown engine, typed JSON, O(1) keyed streaming views, semantic design tokens, slots, user generics, native motion, and `--sandbox` ephemeral generative UIs.

1. **First-class native Zig streaming Markdown engine (`engine/src/lang/markdown/` + `<markdown>`):**
   - Build a zero-dependency, flat `u32`-pool incremental CommonMark + GFM subset parser in `engine/src/lang/markdown/` sharing `foundation/{source,intern}.zig` (same architecture as `lang/yaml/`): headings, paragraphs, emphasis/inline code, fenced code blocks (language + inner byte range for fence-less yank), bullet/ordered/task lists, blockquotes, GFM tables, links (display label + conceal byte range), horizontal rules.
   - **Built for LLM streaming from line 1:** `append(chunk)` freezes completed top-level blocks and re-parses **only the active tail block** (`O(last_block)`, target `< 10 µs` on 10,000-line transcripts). `streaming: true` recovers cleanly on unclosed ```` ``` ```` fences, partial bold/code spans, half-typed `[label](url`, and partial table rows without flickering prior lines.
   - Expose via native Zig C-ABI FFI (and compile cleanly to `wasm32` for future web hosts) and lower **`<markdown text={...} streaming={...} blocks={...} />`** directly into Vex `TextPlan` / `InteractivePlan` spans, conceal marks, and code-block/link hit targets — retiring `lua/ui/markdown/*`.
   - **Rich artifact & embedded component rendering inside Markdown (streaming-safe, zero MDX fragility):** Support a typed `blocks` renderer map on `<markdown>` dispatching fenced blocks straight to Vex `view` components — including inline ```` ```svg ```` blocks (rendered via `<svg>` + `gfx/raster` Kitty pixels or crisp fallback), inline ```` ```vex ```` blocks (compiled in `< 5 ms` via `vex --sandbox` and mounted live inside the document), and custom user `view` blocks (```` ```diff ````, ```` ```chart ````, ```` ```artifact ````) without ever parsing brittle JSX inside raw Markdown prose.
   - **Verification & bench:** Unit tests under `std.testing.allocator` (0 leaks), **1-byte chunk-by-chunk streaming equivalence test** (`append` 1 byte at a time + `finish()` == one-shot `parse(doc)`), embedded ```` ```svg ```` / ```` ```vex ```` / custom block renderer tests, and `engine/bench/markdown/` tracking 10,000-line streaming append µs.
2. **First-class `Json` enum, typed `json.decode<T>`/`encode` & core text/list stdlib (`editor/std/{json,str,list}.vex`):**
   - Built-in `Json` (`null | bool(Bool) | number(Number) | text(Text) | array(List<Json>) | object(Map<Text, Json>)`) plus compiler-derived `json.decode<T>(raw)` / `json.encode(val)` reusing Vex's type schemas so ACP, MCP, and LLM payloads stay concise, typed, and preserve unknown `_meta: Map<Text, Json>` fields.
   - Ship concise `editor/std/str.vex` (wrapping LuaJIT `string.*`) and generic `editor/std/list.vex` (`map`, `filter`, `find`, `sort`, `join`) so text/collection pipelines beat Lua in clarity and token count.
3. **Keyed block memoization (`for item in list key item.id`) + 60fps stream batching:**
   - Memoize projected block slices by `key` so appending tokens to the tail of a 10,000-line transcript skips re-projecting blocks `1..N-1` (`O(last_block)`), preserving folds, extmark IDs, and sticky-bottom scroll anchor without stealing focus.
   - Coalesce high-frequency token bursts into at most one buffer/extmark commit per 16 ms frame.
4. **Token-efficient declarative UI & semantic design system (`editor/std/ui.vex`):**
   - Replace raw hex colors and `winhl` strings with closed, compile-checked design token enums (`tone: normal | muted | accent | ok | warn | error`, `surface: base | raised | sunken | overlay`, `weight: normal | bold`) plus theme highlight groups (`hl="UiTitle"`).
   - Provide **one minimal Flex layout vocabulary** (`<Flex>`, `<Row>`, `<Col>`, `<Pane>`, `<Spacer>` backed by `editor/std/layout.vex` — zero CSS selector/cascade ambiguity) and high-level semantic widgets (`<Card>`, `<Table>`, `<List>`, `<Badge>`, `<KeyHint>`, `<Diff>`, `<Sparkline>`, `<Progress>`).
   - Support declarative row hit annotations (`on_hit(...)` / `hit={...}`), automatic `col_start`/`col_end` tracking, and exhaustive `match` over `Async<T>` inside view trees — reserving `<svg>` strictly for graphics (icons, rings, sparklines, diagrams, pixel canvases).
5. **Component composition (children & named slots) + user-defined generics:**
   - Complete `children` and named slots (`<Modal title="...">{body}</Modal>`).
   - User-defined generics on `struct`, `enum`, `fn`, and `view` (`enum Async<T>`, `struct Page<T>`, `view Picker<T>(...)`) so one typed component library serves files, git hunks, sessions, diagnostics, and symbols.
6. **Sandboxed on-the-fly generative UI (`vex --sandbox --emit ljbc`):**
   - Add `--sandbox` compiler mode that **forbids all `extern` declarations at compile time** (zero `vim.api`, zero `vim.uv`, zero `ffi.load`). Sandboxed views may only use pure Vex, `editor/std/ui`, `<svg>`, `<markdown>`, host-supplied read-only data, and declared UI intents (`open_file`, `copy`, `close`).
   - Support compiling a single ephemeral `.vex` snippet in `< 5 ms` (without touching `editor/dist/vex.ljbc`) and mounting it safely either as a standalone disposable popup/panel **or** inline inside a `<markdown blocks={...}>` ```` ```vex ```` artifact block so agents can generate, typecheck (`vex check --json`), and render live custom UIs on the fly with zero editor/shell risk.
7. **Native Vex animation & motion (`editor/std/anim.vex`) + rewrite Wave 1–3 views:**
   - Implement springs, tweens, easing, breath/shimmer, and camera/scroll interpolation in `editor/std/anim.vex` on top of `timer` + `libtin_raster`, retiring `lua/ui/anim/*`.
   - Rewrite all remaining imperative `lines.push`/`byte_len` views and verbose layouts (`picker/layout.vex`, `winbar.vex`, `ask_card.vex`, etc.) using `editor/std/ui.vex` + `<Flex>` + `<markdown>`, verifying sharp token/LOC reduction and zero perf regressions.

**Milestone 6 Exit Gate:**
- `engine/src/lang/markdown/` passes 0-leak tests, 1-byte streaming equivalence tests, and `< 10 µs` 10k-line append benchmark; `<markdown streaming blocks={...}>` renders live prose, code blocks, tables, concealed links, inline ```` ```svg ```` graphics, inline ```` ```vex ```` sandbox widgets, and custom Vex `view` blocks.
- `Json` + `json.decode<T>`/`encode`, `for ... key`, semantic `editor/std/ui.vex`, generic `Picker<T>`, slotted frames, and `editor/std/anim.vex` all pass across `--emit ljbc` and `--emit nvim`.
- `vex --sandbox` rejects `extern` at compile time and compiles/mounts a live ephemeral dashboard snippet in `< 5 ms` without modifying `editor/dist/vex.ljbc`.
- Every production view in `editor/` uses declarative semantic UI / `<markdown>` / `<svg>` with zero manual byte-offset math; all visual `*_look_spec.lua` tests pass.

---

### Milestone 7: Bottom-Up Lua Elimination & Multi-Host Portability

Move one observable behavior at a time into Vex, including its tests. Use
the dependency waves below to find prerequisites. Several Lua modules can
collapse into a single Vex feature. Delete intermediate models, adapters and
caches when the feature no longer needs them. Keep host operations explicit
so other targets can provide their own implementations.

#### Design notes from the transcript

The [plan panel](../../editor/agent_ui/transcript/plan_panel.vex) projects
entries, theme icons and visibility preferences into an optional model.
An absent model means the host should hide the window. The view and the
overlay read the same model. The folded transcript uses the same progress
calculation. The remaining Lua host owns event history, window lifetime
and animation. Those are the next responsibilities to move.

Record a friction point with the smallest failing example, its impact and
the test that would show it is resolved. Distinguish a compiler issue from
a missing library operation before adding syntax.

| Observation | Current cost | How to verify an improvement |
| --- | --- | --- |
| Two modules privately declare `extern "math" { fn floor(n: Number) -> Number }`. Importing `cells` from the other module produced `duplicate function 'floor'` in the panel. | The panel aliases the binding to `round_down` to avoid a private name in another file. | Compile and run both modules with identical private names on both backends. Keep duplicate declarations within one scope diagnostic. |
| Calling `PlanPanel.project(model)` in a same-file Vex test produced `undefined identifier 'PlanPanel'`. The host can project the exported view. | Inline tests cover the model. A Neovim integration test still checks the actual rows and highlight spans. | Provide a typed way to render a view in a Vex test and assert on lines and spans without mounting a window. Then move those assertions into the panel module. |
| A character count cannot predict the screen width of a plan step. A wide glyph can occupy two cells and a combining mark can occupy none. | The old label clipping could exceed the panel width. | [Neovim display helpers](../../editor/hosts/nvim/display.vex) now measure cells and preserve combining marks. Keep wide, combining and whitespace cases in host tests. |

| Wave | Scope | Migration Rule | Exit Gate |
| --- | --- | --- | --- |
| **Wave A — Pure core & utilities** | `lua/compact.lua`, `lua/core/utils/*`, `lua/core/text.lua`, `lua/ui/shimmer.lua`, `lua/ui/markup.lua`, `lua/ui/widgets.lua` | Pure logic, zero Neovim side effects. Port unit specs straight into `vex test` (`--pure`). | `vex test --pure` + `vex check` + `vex fmt --check` + `make test` green. |
| **Wave B — Core editor & system layer** | `lua/core/event.lua`, `lua/core/Timer.lua`, `lua/core/editor/*`, `lua/core/system/*`, `lua/core/schema/*` | Implement behind portable `editor/std/` contracts backed by `editor/hosts/nvim/api.vex`. | All core tests pass via `vex test`; cold Neovim boot + `bench-startup` green. |
| **Wave C — Surfaces & UI subsystems** | `lua/surfaces/*`, `lua/ui/Lens.lua`, `lua/ui/hl.lua`, `lua/ui/guides.lua`, `lua/ui/notifier/*`, `lua/ui/pixel/*`; delete `lua/ui/anim/*` and `lua/ui/markdown/*` | Removes the `surfaces/` ↔ `editor/` boundary; all surfaces, pixels, streaming markdown, and motion run natively in Vex + Zig. | All surface, UI, and visual `*_look_spec.lua` tests pass. |
| **Wave D — Agent runtime, ACP, MCP & Agent UI** | `lua/acp/*`, `lua/agent/*`, `lua/nvim_mcp/*`, `lua/agent_ui/*`, `lua/sources/*`, `lua/features/*` | Built on M5 `async`/`await` + `async derive` + keyed `SessionStore(id)`. Port subpackage-by-subpackage: `acp` → `agent` → `nvim_mcp` → `agent_ui/session` → `agent_ui/transcript` → `agent_ui/composer` → `agent_ui/picker`. | Full test suite + `--rattle` green; live `:Agent` session + local `native` worker + `:checkhealth agent_ui` verified. |
| **Wave E — Thin Neovim shim** | Remaining `lua/config/*`, `lua/ui/vex.lua`, `init.lua`, remaining `*_spec.lua` → `vex test` | Shrink `environment/config/nvim/init.lua` to a `< 30`-line bootstrapper loading `editor/dist/vex.ljbc` and calling `hosts.nvim.start()`. Retire `lua/architecture/*`, `vusted`, `.busted`, and `scripts/test_helper.lua`. | Zero first-party Lua remains outside `< 30`-line `init.lua` (and temporary `lua/plugins/` retired in M8). `vex test editor/` green; cold boot `< 5 ms`, `errmsg == ""`. |

---

### Milestone 8: Zero-Plugin Pure Vex Editor (Retire `lazy.nvim` & All 14 Third-Party Plugins)

**Objective:** Showcase Vex end-to-end by building the **entire editor itself in Vex + Zig** on top of Neovim as the host kernel — deleting `lazy.nvim` and every third-party Lua plugin in `environment/config/nvim/lua/plugins/` while keeping `std/` and UI components host-agnostic.

| Phase | Plugins Retired | First-Party Vex + Zig + `tin` Replacement | Exit Gate |
| --- | --- | --- | --- |
| **8a — Theme, Icons, Statusline & Tabline** | `tanvirtin/monokai.nvim`, `nvim-web-devicons`, `lualine.nvim`, `bufferline.nvim` | `editor/ui/theme.vex` (Monokai palette wired directly to `std/ui` semantic tokens), `editor/ui/icons.vex`, Vex `statusline` (`<= 0.65 µs`, `0 NYI`), and Vex `tabline` (reactive on buffer/diagnostic events). | Visual parity verified; statusline/tabline benchmarks pass; 4 plugins deleted. |
| **8b — Native LSP, Treesitter, Tools, Format, Lint & Micro-Features** | `nvim-lspconfig`, `mason.nvim`, `mason-lspconfig`, `mason-tool-installer`, `nvim-treesitter`, `conform.nvim`, `nvim-lint`, `nvim-autopairs`, `guess-indent.nvim` | Native Neovim 0.13 `vim.lsp.config()`/`enable()` in `editor/hosts/nvim/lsp.vex`; `tin` recipes (`environment/recipes/`) for LSP/formatter/linter binaries and tree-sitter `.so` grammars + queries (`vim.treesitter.start()`); M5 `async fn` `editor/features/{format,lint}.vex`; pure Vex `autopairs.vex` + `guess_indent.vex`. | All 10 LSP servers, tree-sitter highlights/injections, format-on-save, lint, autopairs, and indent detection verified via `vex test`; 9 plugins deleted. |
| **8c — Picker, File Explorer & Which-Key** | `snacks.nvim` (`picker`, `explorer`, `indent`, `quickfile`), `which-key.nvim` | Native Zig fuzzy scorer FFI (`engine/src/foundation/fuzzy.zig` or `gfx/`) + M5 `async derive` file/grep/buffer/LSP `Picker<T>` + `Explorer` + `guides.vex` + `which_key.vex` built on M6 `std/ui` (`<Flex>`, `<List>`, `<KeyHint>`, `<Card>`). | Sub-millisecond fuzzy ranking, full picker/explorer/which-key tests green; `snacks.nvim` & `which-key.nvim` deleted. |
| **8d — Native VGit in Vex + Zig `libgit2`** | `tanvirtin/vgit.nvim` | `editor/features/vgit/` powered by Zig `libtin_git` (`libgit2` C-ABI FFI + `uv_async_t` worker threads), keyed `RepoStore(root)`, `async derive` live blame/gutter/diffs, `async(queue) fn` hunk/file staging/reset (zero `.git/index.lock` races), and M6 `<Diff>` / `<Flex>` views. | Live gutter, blame, unified/split diff, hunk/file stage/unstage/reset pass `vex test --rattle`; `vgit.nvim` deleted. |
| **8e — Vex Completion & Delete `lazy.nvim`** | `blink.cmp`, `LuaSnip`, `friendly-snippets`, `lazy.nvim` | `editor/features/completion.vex` powered by M5 `async derive` (LSP, path, buffer, JSON snippets), Zig fuzzy matcher, M6 `<Popup>` menu + `<markdown>` doc preview, and Neovim native `vim.snippet.expand()`. Remove `lazy.nvim` bootstrap and `environment/config/nvim/lua/plugins/` entirely. | **0 third-party plugins, 0 `lazy.nvim`, 0 user Lua** (only `< 30`-line `init.lua`). Full cold boot `< 5 ms`, `errmsg == ""`, all `vex test` + `zig build test-vex` + `bench-startup` gates green. |

---

## 5. Anti-Patterns to Avoid (Hard Rules for Executing Agents)

1. **Do not jump ahead to Milestone 7 Lua porting before M2.6, M3, M4, and M4.5 are complete.** Every file ported early creates throwaway shims and double work.
2. **Do not add shims to `nvim_bridge` or grow embedded Lua in `engine/src/vex/backend/runtime.zig`.** Missing capability → implement it properly in M3/M4, not as another escaped Lua helper in Zig.
3. **Do not duplicate full-IR switches.** Use `ir_walk.zig` once M2.6b lands, and always run `ir_verify.zig`.
4. **Do not skip cold-boot or child-Neovim tests.** `vusted` installs the Vex loader via `test_helper.lua`, whereas real `init.lua` startup and `Terminal.open` (`-u NONE`) specs do not. Always test both, and always test `vex.install_loader()` from a cold state (`vex._bundle = nil`, `package.loaded['vim.fs'] = nil`).
5. **Do not commit stale `.ljproto` blobs** while `core.ljproto` / `views.ljproto` / `host.ljproto` still exist — run `cd engine && zig run src/vex/regen_runtime.zig && zig build test-unit` whenever `runtime.zig` changes.
6. **Do not over-scope into settled non-goals:** no self-hosted Vex compiler, no GraphQL, no `mutation`/`resource`/`expect` keyword bloat, no Lean 4 backend, no generic IR model-checker VM, and no shared lexer/parser between YAML and Vex.
7. **Do not leak Neovim or editor-only assumptions into core Vex, `std/`, `lang/markdown/`, or `--sandbox`.** Neovim is Host Target #1, not the language's identity. All `vim.*` externs, buffer/extmark APIs, autocmds, and `winhl` details stay quarantined inside `hosts/nvim/`; `std/` must never import `hosts/`.
8. **Consolidate before expanding.** Keep commits small, atomic, and independently revertible with every Rule 0 gate green before moving to the next commit.
