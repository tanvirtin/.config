# Vex Language & Compiler Specification (v0.1 Draft)

**Vex** (`.vex`, *Vector Expressions*) is a statically typed, logic-capable programming language with first-class **pure SVG** UI expressions, compiled directly to **LuaJIT 2.1 (GC64 / FR2) bytecode** by a Zig 0.17 compiler.

Its north star: **author complete, typed, reactive Neovim plugins and full editor UIs in `.vex` (and native engines in `.zig`) with zero handwritten Lua.**

> **Formal Grammar & Notation:** See [grammar.md](grammar.md) for the complete EBNF specification, operator precedence table, and LL(1)/Pratt disambiguation rules.

---

## 1. Design Principles & Non-Goals

### Principles
1. **Zero handwritten Lua:** Everything from data stores, filtering/sorting logic, and state machines to pure SVG presentation is authored in `.vex`.
2. **LuaJIT-native semantics (zero impedance mismatch):** Every Vex feature maps cleanly onto LuaJIT 2.1's tracing JIT (`lj_record.c`). No metatable OOP hierarchies, no polymorphic runtime helpers, no hidden closure/table allocations in hot loops.
3. **Pure SVG for visuals, separate host declarations for Neovim:** Visual trees speak standard SVG (`<svg>`, `<g>`, `<rect>`, `<circle>`, `<path>`, `<text>`, `<tspan>`, `<defs>`, `<use>`, `<clipPath>`). Window hosting, keymaps, commands, and autocmds live in host declarations (`statusline`, `popup`, `panel`, `view`) — never polluting SVG attributes.
4. **Unidirectional data flow:** `extern` → `store` → `view`. Views read stores reactively (with compiler-inferred subscriptions) and invoke typed actions; views never mutate store or host state directly.
5. **Dual-backend correctness:** Every `.vex` program compiles to both:
   - **`--emit ljbc`** (primary): direct LuaJIT 2.1 GC64/FR2 binary bytecode with native `lineinfo` (Neovim stack traces point straight to `.vex:line`).
   - **`--emit nvim`** (differential oracle): readable Lua source. Every compiler test asserts identical runtime results across both backends.

### Non-Goals
- No JavaScript/Lua truthiness coercion (`if` / `while` / `and` / `or` require strict `Bool`).
- No classes, inheritance, or metatable dispatch.
- No two-way binding (`<=>`) across the host boundary.
- No custom VM or LLVM backend — LuaJIT 2.1 is the in-process VM inside Neovim, and Zig handles native C-ABI libraries.

---

## 2. Lexical & Syntactic Overview

### Comments & Identifiers
- Line comments: `// ...` (and `///` doc comments).
- Identifiers: ASCII `[A-Za-z_][A-Za-z0-9_]*`. Lua 5.1 reserved words (`end`, `local`, `goto`, `then`, `until`, `repeat`, `elseif`) are **legal** Vex identifiers because `--emit ljbc` does not pass through a Lua parser (and `--emit nvim` mangles them cleanly).

### Top-Level Declarations
```vex
use ./shared/icons { StatusDot, SEVERITY_COLORS }
use ./bindings/permissions

const MAX_ITEMS: Number = 200

struct Rule {
  id: Text
  tool: Text
  pattern: Text
  decision: Decision
}

enum Decision: Text { allow, ask, deny }

enum SaveState {
  idle,
  saving(rule_id: Text),
  failed(message: Text),
}

fn format_rule(rule: Rule) -> Text { ... }

extern "agent_ui.permissions" { ... }

export store PermissionsStore { ... }

export popup PermissionsPopup(key: "<leader>ap", command: "VexPermissions") { ... }
export statusline MainStatusline { ... }
export panel InspectorPanel { ... }
export view RuleRow(rule: Rule, on_select: fn(Text)) { ... }
```

### Variables & Mutability
- **`const x = expr`** (or `const x: T = expr`): **deeply immutable** binding. Reassignment AND calling mutating ops (`.push`, `.pop`, `x.field =`, `x[i] =`) on `x` or any value read from another `store` are **compile errors** (zero runtime proxy overhead). When captured by a nested closure, emits LuaJIT's `UV_IMMUTABLE` (`0x4000`) upvalue flag for JIT constant propagation.
- **`let x = expr`** (or `let x: T = expr`): mutable local binding. Supports `=`, `+=`, `-=`, `*=`, `/=`.
- **No implicit globals:** Undeclared identifiers are compile errors.
- **Acyclic module imports:** Circular `use` graphs are rejected at compile time.

### Control Flow & Expressions
- **Blocks are expressions** when their final item is an expression without a trailing `;`:
  ```vex
  const label = {
    let prefix = if urgent { "!" } else { "" }
    format("%s%s", prefix, title)
  }
  ```
- **Strict `if` / `else if` / `else`:** condition must be `Bool`. Works as both statement and expression (compiles directly to `ISF` + `JMP` + `MOV`, zero closure allocation).
- **Optional narrowing (`if let`):**
  ```vex
  if let err = maybe_err {
    report(err.message)
  } else {
    ok()
  }
  ```
  Strictly checks presence (`~= nil`), so `""`, `0`, and `false` enter the `then` branch when wrapped in `T?`.
- **Exhaustive `match`:** works on enums (unit and tagged), strings, numbers, and optionals (`some(v)` / `none`). Missing arms or unreachable arms are compile errors.
  ```vex
  const color = match state {
    .idle => "#9ece6a",
    .saving(id) => "#e0af68",
    .failed(msg) => "#f7768e",
  }
  ```
- **Loops:**
  - `for item in list { ... }` and `for i, item in list { ... }` (0-based `i`, compiled directly to LuaJIT `FORI`/`FORL` — zero iterator closures).
  - `for k, v in map { ... }` (compiled to `ITERC`/`ITERL` with `next`).
  - `for i in 0..n { ... }` (exclusive upper bound) and `0..=n` (inclusive).
  - `while cond { ... }`
  - `break` and `continue` (compiled directly to `JMP` / `UCLO` — no Lua 5.1 `goto` hacks!).
- **Deterministic cleanup (`defer`):**
  - Zig-style block-scoped `defer stmt` / `defer { ... }` runs in LIFO order on normal block exit, `return`, `try` early error return, `break`, and `continue` (return expressions evaluate *before* defers run; `return`/`break`/`continue`/`try` cannot escape a `defer` body). Lowered statically in `lower.zig` with **0 runtime overhead**.

---

## 3.5 Memory & Resource Management (3-Tier Model)

Vex avoids relying on GC finalizers for real resources by separating values from resources across 3 tiers:

| Tier | What Lives Here | Lifetime & Cleanup |
| --- | --- | --- |
| **1. Managed Values** | `Text`, `List<T>`, `Map<K, V>`, `struct`, `enum`, closures | **LuaJIT incremental GC + allocation sinking.** Primitives, unit enums, `(value, err)`, `if`/`match`/`for`/`try`, and `defer` stay in VM registers (0 heap allocs). Flat structs qualify for JIT allocation sinking. |
| **2. Editor & Reactive Resources** | Neovim windows, scratch buffers, extmarks, autocmds, `vim.uv` timers, Kitty tiles, `store` subscriptions | **Compiler-owned mount → unmount scopes.** Acquired on mount, torn down deterministically on unmount or hot-reload (zero `__gc` finalizer races, zero leaked autocmds). |
| **3. Native Zig / C FFI & Handles** | `extern "c"` handles (`libtin_raster` `Canvas`, `libgit2`, future Zig engines), files/locks | **Explicit deterministic cleanup** via block-scoped `defer` (function-local handles) and `store` `on unmount` (long-lived handles). Heavy engines live in Zig with **0 GC**. |

---

## 3. Type System & LuaJIT Memory Representation

Every Vex type has a **flat, predictable LuaJIT representation** (zero hidden wrappers or metatables):

| Vex Type | LuaJIT Representation | Notes |
| --- | --- | --- |
| `Number` | IEEE-754 double / int32 dual-number | Native LuaJIT `KSHORT` / `KNUM` / `ADDVV` |
| `Bool` | `true` / `false` (`KPRI`) | Strict `Bool` in all conditions |
| `Text` | Lua `GCstr` (interned immutable UTF-8) | `KSTR` / `ISEQS` / `CAT`. `text[i]` forbidden; explicit `byte_len(s)`, `display_width(s)`, `truncate(s, cells)`, `chars(s)`. |
| `Void` | 0 return values (`RET0`) | Functions with no return type |
| `Error` | `{ message: Text, code: Text? }` (or bare string normalized at `extern` boundary) | First-class error value |
| `T?` | `T` or `nil` | Optional; `none` literal emits `KPRI VKNIL`. Nested `T??` disallowed. |
| `List<T>` | Dense 1-based Lua array `{ v1, v2, ... }` | **0-based in Vex!** `items[i]` is bounds-checked `-> T` (clear `.vex:line` OOB error); `items.get(i)` returns `T?`. `nil` holes forbidden (`List<T?>` disallowed) so `#list` is always exact. |
| `Map<K, V>` | Lua hash table `{ [k] = v }` | Constructed via `Map { k: v }` / `Map {}`. `map[k]` returns `V?`. `NaN` keys guarded on `Map<Number, V>` writes. `TNEW` pre-sized hash bits. |
| `struct S { ... }` | Flat Lua table `{ f1 = ..., f2 = ... }` | Allocated via `TDUP` (template clone) or `TNEW` for JIT allocation sinking. No metatables. Structural value `==`/`!=`. |
| `enum E { a, b }` | Integer (`0, 1, ...`) | **0 heap allocation.** Fast `ISEQN` / jump-table dispatch. |
| `enum E: Text { a, b }` | Interned Lua string (`"a"`, `"b"`) | **Zero-copy interop** with existing Lua string enums. |
| `enum E { a, b(x: T) }` | Unit variants → bare integer tag (`0`); payload variants → flat `{ _tag = 1, ... }` | Structural value `==`/`!=` (comparing tag + payload; `status == .idle` is a single `ISEQN`). Exhaustive `match`. |
| `opaque H` | Pass-through Lua value / FFI cdata | Type-checked identity; cannot index fields or compare with `==` in Vex. |
| `fn(A, B) -> R` | Plain Lua closure (`FNEW`) | Module bindings packed in 1 `_M` upvalue (never hits 60-upvalue limit); `const` captures marked `UV_IMMUTABLE`. |

### Zero-Copy 0-Based Indexing & Numeric Rules
- `list[i]` → bounds-checked `0 <= i < list.len` (panics with `.vex:line` on OOB), returning `T`; compiles to Lua slot `i + 1`.
- `list.get(i)` → safe optional lookup returning `T?` (returns `none` on OOB).
- `list.len` (or `len(list)`) → `LEN` opcode (`#list`, always O(1)/exact because `nil` holes are forbidden).
- `list.push(v)` → `list[#list + 1] = v` (inlined, 0 closure calls; allowed only on mutable `let` bindings).
- `list.pop()` → returns `T?` (mutable only).
- `list.slice(start, end)` → 0-based half-open `[start, end)`.
- **Integer UI math:** `/` is IEEE-754 floating division; `div(a, b)` is floor integer division (compiles to `math.floor(a / b)` — avoids colliding with `//` comments and prevents float coordinates from hitting `nvim_open_win`).
- **No silent shifting of raw `Number`s:** Editor line/column numbers stay plain `Number`s with explicit semantics (`editor.cursor.line` 1-based gutter line, `editor.cursor.col` 0-based column).

---

## 4. Go-Style Error Handling (`value, err` + `try`)

Vex adopts Go's `(value, err)` model because it maps **1:1** onto LuaJIT's native multi-return calling convention (`RET` with 2 registers) AND matches `~/.tin`'s existing 2-value Lua contract with **zero heap allocation**.

### Declaring & Returning Fallible Functions
A fallible function declares `-> T, Error?` (or `-> Error?` when there is no value):
```vex
fn read_config(path: Text) -> Config, Error? {
  const raw, err = fs.read(path)
  if err != none {
    return none, err
  }
  const parsed = try parse_config(raw)
  return parsed, none
}
```

### Calling & Return Soundness Rules (Compile-Time Enforced)
1. **Coupled return checking (callee):**
   - `return val, none` requires `val: T` (non-none).
   - `return none, err` requires `err: Error` (non-none).
   - `return none, none` and unchecked `return val, err` are **compile errors**.
2. **Explicit binding (Go style, caller):**
   ```vex
   const cfg, err = read_config(path)
   // Here `cfg` has type `Config?` — reading `cfg.host` before checking `err` is a compile error!
   if err != none {
     // here `err` is narrowed to `Error` (non-none)
     notify_error(err.message)
     return
   }
   // here `cfg` is narrowed to `Config` (non-none)!
   ```
   - Ignoring `err` (e.g. `const cfg = read_config(path)`) is a **compile error**.
   - Discarding `const cfg, _ = read_config(path)` keeps `cfg` typed as `Config?` (never unsoundly non-optional).
   - Narrowing triggers whenever control flow proves `err == none` (early exit inside `if err != none`, the `else` branch of `if err != none`, or inside `if err == none`).
3. **`try` propagation shorthand:**
   - Allowed only inside a function returning `-> ..., Error?`.
   - `const cfg = try read_config(path)` narrows `cfg` to `Config` immediately and compiles directly to:
     1. `CALL` receiving 2 registers `(r_val, r_err)`
     2. `ISEQP r_err, VKNIL` + `JMP +2`
     3. `KPRI r_ret0, VKNIL`; `MOV r_ret1, r_err`; `RET r_ret0, 2` (early return!)
   - **Zero wrapper tables, zero `pcall`, zero trace aborts.**

---

## 5. Reactive Data Layer (`store` + `extern`)

### `store` — The Reactive Data Owner
A `store` is a singleton (or keyed instance) reactive state container written in `.vex`. It replaces handwritten Lua adapters.

```vex
export store DiagnosticsStore {
  state items: List<DiagItem> = []
  state last_error: Text? = none

  derive error_count: Number = {
    let n = 0
    for d in items {
      if d.severity == .error { n += 1 }
    }
    n
  }

  on mount, editor.diagnostics_changed {
    items = editor.diagnostics
  }

  fn clear_error() {
    last_error = none
  }
}
```

**Invariants:**
- **Deep read-only outside the store:** Views can read `DiagnosticsStore.items` and `DiagnosticsStore.error_count`, and call `DiagnosticsStore.clear_error()`, but writing `DiagnosticsStore.items = ...` OR mutating `DiagnosticsStore.items.push(...)` from a view is a **compile error**.
- **Glitch-free atomic batching & acyclic `derive`s:** Cyclic `derive` dependencies are rejected at compile time (DAG check). Every `store` action runs as an atomic batch — all `state` writes commit together, dirty `derive`s recompute once in topological order, and **one** coalesced redraw is scheduled. Mutating `state` inside `derive` or `<svg>` is a compile error.
- **Neovim `E5560` fast-event safety:** The reactive scheduler always coalesces redraws through `vim.schedule` and automatically guards `timer` and `extern event` callbacks with `vim.in_fast_event()`.
- **Compiler-inferred subscriptions:** The compiler walks each view's IR to collect the exact set of `(store, field)` and `editor.*` reads. Only when one of those fields changes does the view schedule a coalesced redraw (no blanket `OptionSet:*` or keystroke-storm flicker!).
- **Lifecycle safety:** `on mount` runs once when the first subscriber activates the store; `on unmount` cleans up when the last subscriber disconnects; reload swaps owner tokens cleanly with 0 leaked autocmds or timers.
- **Built-in `editor` store (editor-agnostic):** `editor.buffer`, `editor.cursor`, `editor.diagnostics`, `editor.mode`, plus actions `editor.jump(buffer: BufferId, line: Number, col: Number)`, `editor.open(path)`, `editor.close()`. Uses `opaque BufferId` (never Neovim raw `bufnr`) so `.vex` plugins transfer cleanly across Neovim (`--emit ljbc`), a standalone Zig editor (`--emit zig`), or WebAssembly (`wasm32`). Standard editor plugins need **zero `extern` declarations**.

### `extern` — Typed Boundary to Existing Lua & Future Zig FFI
`extern` bridges Vex to (a) existing Lua modules during migration, (b) Neovim APIs inside Vex's stdlib, and (c) native Zig `.dylib`s via LuaJIT FFI:

```vex
// Existing Lua module (lazy require, direct CALL, zero wrapper glue)
extern "agent_ui.permissions" {
  fn load_policy() -> List<Rule>, Error?
  fn set_decision(id: Text, decision: Decision) -> Bool, Error?
  event policy_changed = subscribe("changed")
}

// Future native Zig shared library (compiles to LuaJIT ffi.cdef + ffi.load)
extern "c" "libtin_raster" {
  opaque Canvas
  fn tin_canvas_create(w: u32, h: u32) -> Canvas?
  fn tin_canvas_destroy(c: Canvas)
}
```

**Boundary Safety (Avoiding the Teal / TSTL Trap):**
- In **dev / test builds** (default during development), every `extern` return emits a lightweight shape/`nil` validator at the boundary that fails immediately with exact module + `.vex:line` diagnostics if Lua breaks the declared contract.
- In **release builds**, trusted internal `extern`s run unguarded at raw LuaJIT speed, while untrusted boundaries (`extern checked "..."`, e.g. MCP JSON feeds) keep runtime validation enabled.

---

## 6. Pure SVG Visual Layer & Host Separation

### Strict Separation of Concerns
- **Visual primitives stay pure SVG:**
  `<svg>`, `<g>`, `<rect>`, `<circle>`, `<line>`, `<path>`, `<text>`, `<tspan>`, `<defs>`, `<use>`, `<clipPath>`, plus presentation attributes (`fill`, `stroke`, `opacity`, `font-weight`, `viewBox`, `clip-path`, `style="#def"`).
- **Neovim hosting lives on the host declaration, never on SVG nodes:**
  - `statusline Name { ... }` — binds `%!v:lua.__VEX_STATUSLINES.<Name>()`, coalesced redraws, multi-window aware.
  - `popup Name(key: ..., command: ..., border: ..., width: ..., max_height: ..., keys: { ... }) { ... }` — floating window host, auto-sized, reload-safe.
  - `panel Name(position: "bottom" | "right", ...) { ... }` — split pane host.
  - `view Name(params...) { ... }` — pure reusable component (composable inside any host or other view; supports `port` parameters for decoupled components).
- **Interactive controls & timers:**
  - `<input value={query} debounce={120} placeholder="..." prompt="> " on:change={...} on:submit={...} />` — host-owned editable Neovim input buffer with built-in timer debouncing (never fires per-keystroke filter storms).
  - `timer name every|after <ms> [when <cond>] { ... }` — reconciled `vim.uv` timer with automatic stop/cleanup on unmount.
- **Two-tier Neovim projector (carried forward from our proven Pact runtime):**
  - Document-root `<svg>` (no `viewBox`) lowers `<text>`/`<tspan>`/`<g>` to native Neovim lines + incremental prefix/suffix `nvim_buf_set_lines` + diffed extmarks.
  - Sized `<svg width={W} height={H} viewBox="...">` rasterizes vectors via native Zig `libtin_raster` to pooled Kitty graphics tiles with automatic text fallback.

---

## 7. LuaJIT 2.1 (GC64 / FR2) Bytecode Backend (`--emit ljbc`)

Core rules enforced by `engine/src/vex/backend/ljbc.zig`:

1. **Exact Target Wire Format:**
   - Header: `\x1bLJ`, `BCDUMP_VERSION = 0x02`, `BCDUMP_F_FR2 = 0x08`, chunkname `@<path>.vex`.
   - Prototypes emitted **child-before-parent** so `BCDUMP_KGC_CHILD` pops in exact LIFO order on load.
   - `KGC` constants serialized in **reverse index order** (`sizekgc - 1 - d`).
   - `KNUM` encoded with 33-bit ULEB128 (int32 fast path / IEEE-754 double).
   - Native `debug` section (`lineinfo` + `uvinfo` + `varinfo`) mapping every `BCIns` to its exact `.vex` line number — **zero `--@vex` comment scraping needed**.
2. **LuaJIT Trace-Recorder Safety (`lj_record.c`):**
   - **Strict LIFO sequential register allocation** (`SlotPool` bump stack, never reusing lower holes; compile-time guard `< 250` slots).
   - **FR2 2-slot call frames:** `[base] = callee`, `[base + 1] = VM frame link (untouched)`, `[base + 2 ..] = args`.
   - **Tight `JMP` operand `A`** set to current high-water slot to shrink JIT side-exit snapshots.
   - **Explicit `UCLO`** on exiting scopes, jumping past captured upvalues, and **per `for`-loop iteration** whenever a loop variable is captured by a closure (prevents stale loop-variable capture bugs); **`KPRI VKNIL`** (never `KNIL`) for single-slot nil clears.
   - **Single `_M` module upvalue:** Closures capture module-level `const`s, sibling `fn`s, and `extern` handles through one immutable `_M` upvalue so large modules never hit LuaJIT's 60-upvalue limit.
   - **LuaJIT 2.1 opcode table** (including `ISTYPE`, `ISNUM`, `TGETR`, `TSETR`).
3. **Verification Gates:**
   - **Differential Oracle:** Every test compiles with BOTH `--emit ljbc` and `--emit nvim`, runs both in headless Neovim (`load()`), and asserts byte-for-byte identical outputs and error values.
   - **JIT Trace Gate:** Hot-loop benchmarks run under `luajit -jv` asserting **0 trace aborts** on Vex-generated loops and expressions.

---

## 8. Clean-Slate Compiler Architecture (`engine/src/vex/`)

Completely separate from `engine/src/pact/` (leaving all 28 production `.pact` views working uninterrupted until migration). Follows the repository's strict **Ring 0–4 Zig 0.17 onion** enforced in `engine/tests/architecture/rules.zig`:

```text
engine/src/vex/
├── Ring 0 (Value primitives — no imports from higher rings)
│   ├── span.zig           # Byte/line/col source spans
│   ├── diagnostic.zig     # file:line:col errors & notes
│   └── token.zig          # Lexer tokens & keywords
├── Ring 1 (Frontend — imports Ring 0 only)
│   ├── lexer.zig          # Single-pass UTF-8 lexer (logic + SVG mode)
│   ├── ast.zig            # Typed AST arenas (unmanaged ArrayLists)
│   └── parser.zig         # Recursive-descent parser (Pratt exprs + SVG)
├── Ring 2 (Semantic IR & Analysis — imports Rings 0–1)
│   ├── types.zig          # Structural & nominal type table (struct, enum, List, Map, Error)
│   ├── ir.zig             # Typed SSA/structured IR (logic + store + SVG + host)
│   ├── checker.zig        # Type checker, exhaustive match, err-handling & narrowing
│   ├── lower.zig          # AST → typed IR + static dependency/subscription inference
│   └── optimizer.zig      # Dead-code pruning, constant folding, branch simplification
├── Ring 3 (Backends — imports Rings 0 & 2 ONLY, never Ring 1)
│   └── backend/
│       ├── ljbc_format.zig   # Pure LuaJIT 2.1 FR2 binary serializer (ULEB128, proto, debug)
│       ├── ljbc_slots.zig    # Strict LIFO SlotPool + FR2 call-frame allocator
│       ├── ljbc.zig          # IR → LuaJIT 2.1 bytecode compiler (--emit ljbc)
│       ├── lua_ast.zig       # Minimal typed Lua AST printer
│       ├── nvim.zig          # IR → Lua source differential oracle (--emit nvim)
│       └── runtime.zig       # Embedded tree-shaken host helpers (patch_buffer, sync_input, timers)
└── Ring 4 (Driver & CLI — imports Rings 0–3)
    ├── compiler.zig       # Multi-module loader, cycle detection, --bundle, driver API
    └── ../vex_main.zig    # `vex` CLI binary (--emit ljbc|nvim|ir, --bundle, --check)
```

---

## 9. Staged Delivery Plan (Vertical Slices, Each Gate-Verified)

| Milestone | Scope | Acceptance Gate |
| --- | --- | --- |
| **M1: Core Language + Direct Bytecode** | `const`/`let`, `fn`, `struct`, unit & tagged `enum`, 0-based `List<T>`, `Map<K, V>`, `if`/`else`/`if let`, exhaustive `match`, `for`/`while`/`break`/`continue`, `value, err` + `try`, **`--emit ljbc`** + **`--emit nvim`** | Headless Neovim `load()` runs all core fixtures identically in `--emit ljbc` and `--emit nvim`; native `.vex:line` stack traces verified; `luajit -jv` reports 0 trace aborts; `std.testing.allocator` 0 leaks; `zig build architecture` green. |
| **M2: Data Layer (`store` + `extern`)** | `store` (`state`, `derive`, `on`, actions), `extern` (Lua lazy `require` + dev boundary guards + `extern "c"` FFI), built-in `editor` store, static dependency inference | Zero-Lua `store` talking to a live Lua module + `editor.*`, proving boundary guards catch `nil`/shape lies at `.vex:line` and teardown leaves 0 leaked subscriptions. |
| **M3: Pure SVG + Host Runtime + Tree-sitter** | Pure `<svg>` views, `statusline`/`popup`/`panel`, `<input debounce={ms}>`, `timer`, incremental buffer/extmark patcher, `tree-sitter-vex` grammar | Recreate Statusline + filterable DiagnosticsPopup + live PermissionsPopup in **100% `.vex` (0 Lua glue)**; benchmark cold load (`< 0.5 ms`) and 500-update burst against Lua & Pact. |
| **M4: Strangler-Fig Cutover & Cleanup** | Migrate `environment/config/nvim/pact/*.pact` + remaining UI Lua wrappers to `vex/*.vex` compiled to a single `dist/vex.ljbc` bundle; delete `engine/src/pact/` and legacy Lua adapters | Full Neovim test suite + architecture suite green; 0 handwritten UI Lua; single compiled `.ljbc` dist. |
