# Vex Performance & Compiler Optimization Plan

Updated after `h2`'s `zig build test-vex` conformance suite, shared bundle runtime
factory, and Phase 1b precompiled FR2 runtime proto linking (`dist/vex.ljbc`:
**149,026 B → 48,760 B → ~37 KB**, **0 embedded Lua source**, **0 nested
`load()` calls**, median in-process `load + init` **0.024 ms** over 25 runs —
**~71× faster** than baseline!).

**Rule 0:** Correctness gates first. Every optimization below must keep `--emit ljbc`
and `--emit nvim` semantically identical under `zig build test-vex` (all 1,834+
checks across both emitters and both `JIT on` / `JIT off` modes).

---

## Already Landed in Working Tree (`h2`)

- **Unified verification gate (`zig build test-vex`):**
  - 4 diagnostic snapshot checks, 804 conformance/matrix/stateful-model fixtures
    × 2 JIT modes, 96 seeded random programs × 2 JIT modes, 15 differential
    suites × 2 JIT modes, and bundle isolation + host lifecycle (`JIT on`/`off`).
- **Shared bundle runtime factory (`ljbc.zig`, `nvim.zig`, `runtime.zig`):**
  - Deduplicated the 4× repeated ~32 KB Lua runtime across bundled modules
    (`-100 KB` / **3.06× smaller**, **4.2× faster cold load**).
  - Pure-logic bundles emit **0** runtime `load()` calls.
- **Host & rollback hardening:**
  - `_G.__VEX_POPUP_OWNERS` cross-chunk popup ownership teardown, clearing
    `_G.__VEX_STATUSLINES[name]`, duplicate bundle stem rejection, and `nil`-safe
    rollback restore (`for k in pairs(dirty)`).

- **Phase 1b precompiled FR2 runtime linking (`core.ljproto` / `views.ljproto`):**
  - Linked deterministic stripped LuaJIT 2.1 FR2 runtime prototypes directly into
    `.ljbc` (`dist/vex.ljbc` **~37 KB**, **0 embedded Lua**, **0 nested `load()`
    calls**, **0.024 ms** median `load + init` over 25 runs, 1,024-program sweep
    and host tests green).
  - Pure modules link 0 runtime protos; store/extern users share `core.ljproto`;
    view users additionally share `views.ljproto` with 8-byte source fingerprint
    verification in compiler tests.
  - **Workflow note (see `engine/src/vex/backend/README.md`):** after any edit to
    helper bodies in `runtime.zig`, run `cd engine && zig run src/vex/regen_runtime.zig && zig build test-vex && zig build`
    and commit updated `core.ljproto` / `views.ljproto`.

---

## 0. Measurement Harness & Profiling Baseline (Before Next Perf Commit)

Add `engine/tests/vex/vex_bench.lua` (5 runs on the same Neovim + LuaJIT build,
reporting **median / p95**, KB allocated via `collectgarbage("count")`, and
`jit.v` compiled trace / abort counts):

1. **Cold bundle load:** bundle bytes, `load()` count, runtime bytes parsed, cold load ms.
2. **Statusline repaint (500×):** µs/render + KB allocated.
3. **Reactive popup render (500×, 50 rows):** µs/render + KB allocated (`ljbc` vs `nvim` — also diagnose why `ljbc` currently runs `13.23 µs` vs `nvim` `11.85 µs` on the 500-render popup microbench!).
4. **Large streaming buffer patch (5,000 lines, appending 1 line × 100):** µs/patch (line diff + extmarks).
5. **Store action throughput (10,000 actions):** infallible action vs fallible action, 1 mutated field with 8 derives.
6. **JIT trace gate (`jit.v` / `jutil`):** trace count and **0 NYI trace aborts** on hot render, patch, and store paths.

---

## Phase 1c: Capability Tree-Shaking & Emitted Host Manifest

1. **Fine-grained capability tree-shaking:**
   - Further split view helpers (`svg_projector`, `statusline`, `popup`, `input`,
     `timer`) if bundle size warrants it once more production views migrate.
2. **Emitted host activation manifest:**
   - Export host metadata from `.ljbc` bundles so `lua/ui/vex.lua` activates
     exported popups/panels/statuslines without hardcoded module lists (`correctness-plan.md` §3).

---

## Phase 2: Dirty-Range Extmarks & Viewport Painting *(Biggest Real-World Neovim Win)*

1. **Dirty-range extmark patching in `_patch_buffer`:**
   - `_patch_buffer` currently diffs lines by prefix/suffix (`[pre, n_next - suf)`),
     **but** calls `nvim_buf_clear_namespace(buf, ns, 0, -1)` and re-applies every
     extmark in the entire buffer every frame (`O(N)`).
   - Clear and re-apply extmarks **only** on `[pre, n_next - suf)` plus any line
     whose span list actually changed.
   - **Target:** 5,000-line streaming transcript append drops from `O(N)` (~10+ ms)
     to **`O(1)` (`< 50 µs`)**.
2. **Viewport-only painting via `nvim_set_decoration_provider` (large `panel` lists):**
   - For scrollable panels exceeding a row threshold (e.g. >200 lines), paint
     extmarks lazily in `on_win` / `on_line` strictly for visible viewport rows.
   - **Target:** Constant `O(viewport)` highlight cost even at 100,000 rows.
3. **Frame coalescing & priority lanes:**
   - Coalesce bursty store notifications into one redraw per `vim.schedule` turn;
     keep `<input>` typing immediate while coalescing heavy `derive`/list repaints.

---

## Phase 3: Ring 2 Static Reactivity & Zero-Cost Rollback

All analyses live in Ring 2 (`lower.zig` / `optimizer.zig`) so `--emit ljbc`,
`--emit nvim`, and future Zig/WASM backends all benefit identically:

1. **Compile-time `u32` dependency bitmasks for `store`:**
   - Stamp each state field and derive in the `lower.zig` DAG with a bitmask.
   - On commit, skip any derive where `bit.band(dirty_mask, d.dep_mask) == 0`,
     and notify only view subscribers whose `used_fields_mask` overlaps `dirty_mask`.
2. **Static infallibility & minimal write-set rollback:**
   - Compute `can_throw: bool` and `write_mask: u32` per store action in Ring 2
     (combining with `h2`'s CoW draft / alias diagnostics from `correctness-plan.md` §2).
   - `!can_throw` actions emit **zero** snapshot / rollback / `pcall` overhead.
   - Fallible actions snapshot **only** fields in `write_mask` (never cloning
     untouched large lists in the same store).

---

## Phase 4: Zero-VDOM Direct-to-Plan Compilation & Static Hoisting

1. **Compile-time highlight baking & `<defs>` resolution:**
   - Register constant `fill="#..."` / `font-weight="bold"` highlight groups **once
     at module load** and bake literal group names (`"VexHl_7aa2f7_b"`) into the
     bytecode constant pool (`KSTR`) — removing per-chunk `_ensure_hl` calls and
     `:gsub` trace aborts.
   - Resolve static `<use href="#id" />` at compile time (zero `_collect_defs` walk).
2. **Direct-to-Plan SVG emission (No Virtual DOM):**
   - Lower `<svg>` in Ring 2 directly to flat `emit_line` / `emit_span` /
     `emit_action` / `emit_input` IR ops instead of allocating `{ tag, attrs, children }`
     VDOM tables and walking them in `project_svg`.
   - Lower `statusline` hosts straight to a single flat LuaJIT `CAT` expression
     with baked `%#VexHl_...#` markers.
   - **Target:** Statusline repaint `~13 µs → < 1 µs` (**0 table allocations**);
     50-row popup projection **5×–10× faster** with **>80% less GC**.
3. **Static row hoisting & keyed row memoization:**
   - Hoist constant `<text>` rows into module constants (0 allocs/render).
   - Skip re-projecting unchanged rows in `for item in list key item.id`.

---

## Phase 5: LuaJIT 2.1 Bytecode & Trace-Compiler Polish

1. **Close & beat the `ljbc` vs `nvim` microbench gap (`13.23 vs 11.85 µs`):**
   - Inspect `jit.dump` on the popup render to eliminate extra `TNEW(0, 0)` rehashing,
     repeated `_M` table lookups, and binary `..` chains (emit multi-operand `CAT`).
2. **Emit `TNEW(narr, nrec)` & `TDUP` constant templates in `ljbc.zig`:**
   - Use exact known `struct` field counts and `List` literal sizes in `TNEW`, and
     emit `TDUP` for constant-shape struct/span templates — eliminating hash
     construction and unlocking LuaJIT **Allocation Sinking** (0 GC).
3. **Eliminate NYI trace aborts in runtime hot paths:**
   - Replace `pairs(subs)` in `notify_subs` with a dense integer array.
   - Move `pcall` out of per-extmark loops (validate handle once per patch).
   - Lower simple `format("%s:%d", a, b)` calls to `tostring` + `CAT`.
4. **Dense enum `match` dispatch + native Zig FFI (`extern "c"`):**
   - Jump/table dispatch for ≥4-arm unit enum `match`; keep >10k-item fuzzy/diff/raster
     workloads in Zig `.dylib`s via zero-copy LuaJIT FFI.

---

## Clean Handoff & Ownership (When `h2` Resumes)

1. **Commit `h2`'s current green working tree** (`zig build test-vex` + shared
   bundle factory — already verified green!).
2. **`h2` finishes:** Phase 1b (zero-`load()` precompiled runtime proto linking in
   `.ljbc` + host manifest) and remaining `correctness-plan.md` §2 items (split
   store data/control handles, CoW drafts + alias diagnostics, staged reload).
3. **`h1` leads:** Phase 0 (`vex_bench.lua` + `jit.dump` gap analysis) → Phase 2
   (dirty-range extmarks + viewport `decoration_provider`) → Phase 3–5 (Ring 2
   bitmasks, infallibility/write-set rollback, Zero-VDOM + highlight baking,
   `TNEW`/`TDUP`/`CAT` LuaJIT polish) + Wave 1–3 UI strangler-fig migration.
