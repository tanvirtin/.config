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
| **M4: Self-Host Runtime in Vex & Gut `runtime.zig`** | **NEXT** | Move `writeViews` + `writeHost` (~2,400 LOC Lua-in-Zig) into `editor/hosts/nvim/` + `editor/std/`; delete `views.ljproto` & `host.ljproto`; cap `runtime.zig` at `<= 350` embedded Lua lines. |
| **M4.5: Built-in Test Framework (`test` + `vex test`)** | **PENDING** | Top-level `test "..."` blocks (stripped to 0 B in prod), `editor/std/test.vex`, auto pure (`luajit`) vs. host (`nvim`) routing, clean per-test teardown. |
| **M5: Async, Reactive Data, Keyed Stores & Verification** | **PENDING** | `async`/`await`, `async derive` (`Async<T>`), store `async(drop|queue|latest) fn`, keyed stores, Zig `uv_async` FFI, `invariant` + runtime-protocol BFS + deterministic schedule rattling. |
| **M6: Declarative UI, Composition, Generics & Motion** | **PENDING** | Declarative text/span/hit views, slots/`children`, user-defined generics (`Picker<T>`, `Async<T>`), `editor/std/anim.vex` retiring `lua/ui/anim/`. |
| **M7: Bottom-Up Lua Elimination (Waves A–E)** | **PENDING** | Migrate remaining Lua into `editor/` ring-by-ring, port `*_spec.lua` to `vex test`, shrink `init.lua` to `< 30`-line bootstrap shim, enable future `--emit zig` / `wasm32` hosts. |

---

## 1. North Star, 3-Layer Architecture & Locked Non-Goals

**Goal:** Author 100% of Tin's editor UI, runtime, agent workbench, tests, and config in **Vex** (`.vex`) backed by a **Zig 0.17** native engine — separated from Neovim dotfiles so the same `editor/` codebase compiles to LuaJIT 2.1 (`--emit ljbc`) for Neovim today and can target native Zig TUIs or `wasm32` tomorrow, leaving only a `< 30`-line `init.lua` host shim inside Neovim.

### Three-Layer Repository Layout

| Layer | Location | Language | Owns |
| --- | --- | --- | --- |
| **Layer 1: Native Engine** | `engine/` | **Zig 0.17** | Compilers (`vex`, `schemalang`), shared foundation (`yaml`, `raster`, `tui`, `source`, `diagnostic`, `intern`, `platform`), C-ABI FFI (`raster`, future `libtin_git`), and `tin` CLI. |
| **Layer 2: Portable Editor** | `editor/` | **Vex** (`.vex`) | Stdlib (`std/`), design/UI (`ui/`), surfaces (`surfaces/`), agent workbench (`agent_ui/`), exported hosts (`plugins/`), and isolated host adapters (`hosts/nvim/`, future `hosts/wasm/`, `hosts/tui/`), compiled to `editor/dist/vex.ljbc`. |
| **Layer 3: Environment & Host Shims** | `environment/` | **YAML + thin Lua** | Workstation recipes, binaries, skills, plus `environment/config/nvim/` acting strictly as the Neovim host adapter (`init.lua`, `ftdetect/`, `queries/`, `treesitter/`, `Makefile`, shrinking legacy `lua/`). |

### Locked Architectural Decisions (Do Not Re-Litigate)
1. **Keep the compiler in Zig 0.17.** Do **not** self-host the `vex` compiler in Vex. Vex writes 100% of its own runtime, stdlib, tests, and editor (`editor/`); Zig owns native compilation, formatting, LSP, YAML, rasterization, and background OS worker threads.
2. **Never hide Lua inside Zig strings.** Replacing Lua means writing logic in `.vex`, *not* moving `.lua` files into multiline strings in `engine/src/vex/backend/runtime.zig`. `core.ljproto` stays strictly `< 300` LOC of irreducible VM/store/index intrinsics.
3. **Keep `editor/` portable.** Only `editor/hosts/nvim/` may reference `vim.*`. Everything in `editor/{std,ui,surfaces,agent_ui,plugins}/` talks to abstract `editor.*` and `editor/std/host.vex` contracts.
4. **Minimal keyword discipline:**
   - Do **not** embed a GraphQL-like query language.
   - Do **not** add `mutation`, `policy`, `optimistic`, `resource`, `debounce`, `cache`, `describe`, `it`, or `expect` keywords.
   - Use the clean 2×2 `store` matrix (`derive` / `async derive` for reads; `fn` / `async fn` for writes) with named options (`(debounce: 30, cache: 32)`), plus `test` and `invariant`.
5. **No `--emit lean` backend and no generic Zig IR model-checker VM.** Verify real compiled bytecode with `invariant`, one small runtime-protocol BFS test, and deterministic schedule rattling over `ljbc`.
6. **Share compiler plumbing in `foundation/lib/`, never lexers/parsers/ASTs.** `yaml`, `schemalang`, and `vex` share `source.zig`, `diagnostic.zig`, and `intern.zig`, while keeping language-specific lexers, parsers, and ASTs completely decoupled.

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
   - `editor/std/host.vex` — `mount_plan`, `mount_panes`, pane tree layout, TTL timers, `get_lines`, `bind_keys`, `dispatch`, `update`, `unmount` / `WinClosed` / `BufWipeout` teardown.
   - `editor/std/view.vex` — statusline, popup, and panel activation, cross-chunk owner tokens, atomic reload staging, `<input debounce>` sync, `timer` reconciliation.
3. **Gut `engine/src/vex/backend/runtime.zig`:**
   - Delete `nvim_bridge`, `hasNvimSymbol`, `writeViews`, `writeHost`, `views.ljproto`, and `host.ljproto`.
   - Keep ONLY the minimal VM kernel in `core.ljproto` (`load_extern`, `_check_val`, checked index trap, reactive store cell/bitmask/rollback primitives — **under 300 LOC**).
   - Tighten the `engine/tests/architecture/rules.zig` ratchet on `runtime.zig` embedded Lua lines to `<= 350`.
4. **Benchmark & verify:**
   - Run `nvim -u NONE -i NONE --headless -l engine/tests/vex/vex_bench.lua engine/zig-out/bin/vex` and record results in [benchmarks.md](benchmarks.md).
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

### Milestone 6: Expressive Declarative UI, Composition, Generics & Native Motion

**Objective:** Match Svelte 5 / SolidJS expressiveness for Neovim and TUI apps, eliminate manual `lines.push`/`byte_len` builders, and retire `lua/ui/anim/`.

1. **Declarative text/span/hit lowering:**
   - Support theme highlight groups (`hl="UiTitle"`, `"UiMuted"`, `"UiAccent"`) alongside hex colors without forcing hex baking.
   - Support declarative row hit annotations (`on_hit(...)` / `hit={...}`) compiling directly to flat `hits` arrays (zero manual `lines.len - 1` math).
   - Allow `view` components to project directly to `TextPlan` / `InteractivePlan` with automatic `col_start`/`col_end` tracking (`CAT` + flat arrays) and exhaustive `match` over `Async<T>` inside view trees.
   - Reserve `<svg>` (`<rect>`, `<circle>`, `<path>`, `<clipPath>`, `<defs>`) for vector/pixel/canvas graphics and multi-pane spatial layouts.
2. **Component composition with children & named slots:**
   - Complete `children` and named slot support (`<Modal title="..."><slot name="footer">...</slot>{body}</Modal>`) so frames, popups, cards, and split containers compose arbitrary views cleanly.
3. **User-defined generics (`struct`, `enum`, `fn`, `view`):**
   - Monomorphized or type-erased generics on user declarations (`enum Async<T>`, `struct Page<T>`, `view Picker<T>(items: List<T>, ...)`), enabling one reusable typed component library across files, git hunks, sessions, diagnostics, and symbols.
4. **Native Vex animation & motion (`editor/std/anim.vex`):**
   - Implement springs, tweens, easing, breath/shimmer, and camera/scroll interpolation in Vex on top of `timer` + `libtin_raster`, replacing `lua/ui/anim/*` outright.
5. **Rewrite Wave 1–3 views declaratively:**
   - Migrate all remaining imperative `lines.push`/`byte_len` views in `editor/agent_ui/` and `editor/surfaces/` to declarative syntax with zero perf/allocation regressions.

**Milestone 6 Exit Gate:**
- Every production view in `editor/` is authored declaratively with zero manual byte-offset math.
- Generic `Picker<T>` and slotted `Modal`/`Panel` frames pass across `--emit ljbc` and `--emit nvim`.
- `editor/std/anim.vex` replaces `lua/ui/anim/` with all animation and `*_look_spec.lua` tests green.

---

### Milestone 7: Bottom-Up Lua Elimination & Multi-Host Portability

**Objective:** Migrate all remaining Lua modules and `*_spec.lua` tests into `editor/` in strict dependency-ring order (pure leaves first, entrypoints last), leaving `editor/` clean and ready for future `--emit zig` / `wasm32` hosts.

| Wave | Scope | Migration Rule | Exit Gate |
| --- | --- | --- | --- |
| **Wave A — Pure core & utilities** | `lua/compact.lua`, `lua/core/utils/*`, `lua/core/text.lua`, `lua/ui/shimmer.lua`, `lua/ui/markup.lua`, `lua/ui/widgets.lua` | Pure logic, zero Neovim side effects. Port unit specs straight into `vex test` (`--pure`). | `vex test --pure` + `vex check` + `vex fmt --check` + `make test` green. |
| **Wave B — Core editor & system layer** | `lua/core/event.lua`, `lua/core/Timer.lua`, `lua/core/editor/*`, `lua/core/system/*`, `lua/core/schema/*` | Implement behind portable `editor/std/` contracts backed by `editor/hosts/nvim/api.vex`. | All core tests pass via `vex test`; cold Neovim boot + `bench-startup` green. |
| **Wave C — Surfaces & UI subsystems** | `lua/surfaces/*`, `lua/ui/Lens.lua`, `lua/ui/hl.lua`, `lua/ui/guides.lua`, `lua/ui/notifier/*`, `lua/ui/markdown/*`, `lua/ui/pixel/*`; delete `lua/ui/anim/*` | Removes the `surfaces/` ↔ `editor/` boundary; all surfaces, pixels, and motion run natively in Vex. | All surface, UI, and visual `*_look_spec.lua` tests pass. |
| **Wave D — Agent runtime, ACP, MCP & Agent UI** | `lua/acp/*`, `lua/agent/*`, `lua/nvim_mcp/*`, `lua/agent_ui/*`, `lua/sources/*`, `lua/features/*` | Built on M5 `async`/`await` + `async derive` + keyed `SessionStore(id)`. Port subpackage-by-subpackage: `acp` → `agent` → `nvim_mcp` → `agent_ui/session` → `agent_ui/transcript` → `agent_ui/composer` → `agent_ui/picker`. | Full test suite + `--rattle` green; live `:Agent` session + local `native` worker + `:checkhealth agent_ui` verified. |
| **Wave E — Thin Neovim shim & multi-host readiness** | Remaining `lua/config/*`, `lua/ui/vex.lua`, `init.lua`, remaining `*_spec.lua` → `vex test` | Shrink `environment/config/nvim/init.lua` to a `< 30`-line bootstrapper loading `editor/dist/vex.ljbc` and calling `hosts.nvim.start()`. Retire `lua/architecture/*`, `vusted`, `.busted`, and `scripts/test_helper.lua`. Opens the door for `editor/hosts/wasm/` and `editor/hosts/tui/` (`--emit zig`). | Only `init.lua` shim + third-party `lazy.nvim` specs remain in Lua. `vex test editor/` green; cold boot `< 5 ms`, `errmsg == ""`. |

---

## 5. Anti-Patterns to Avoid (Hard Rules for Executing Agents)

1. **Do not jump ahead to Milestone 7 Lua porting before M2.6, M3, M4, and M4.5 are complete.** Every file ported early creates throwaway shims and double work.
2. **Do not add shims to `nvim_bridge` or grow embedded Lua in `engine/src/vex/backend/runtime.zig`.** Missing capability → implement it properly in M3/M4, not as another escaped Lua helper in Zig.
3. **Do not duplicate full-IR switches.** Use `ir_walk.zig` once M2.6b lands, and always run `ir_verify.zig`.
4. **Do not skip cold-boot or child-Neovim tests.** `vusted` installs the Vex loader via `test_helper.lua`, whereas real `init.lua` startup and `Terminal.open` (`-u NONE`) specs do not. Always test both, and always test `vex.install_loader()` from a cold state (`vex._bundle = nil`, `package.loaded['vim.fs'] = nil`).
5. **Do not commit stale `.ljproto` blobs** while `core.ljproto` / `views.ljproto` / `host.ljproto` still exist — run `cd engine && zig run src/vex/regen_runtime.zig && zig build test-unit` whenever `runtime.zig` changes.
6. **Do not over-scope into settled non-goals:** no self-hosted Vex compiler, no GraphQL, no `mutation`/`resource`/`expect` keyword bloat, no Lean 4 backend, no generic IR model-checker VM, and no shared lexer/parser between YAML and Vex.
7. **Consolidate before expanding.** Keep commits small, atomic, and independently revertible with every Rule 0 gate green before moving to the next commit.
