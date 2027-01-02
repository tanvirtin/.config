# Vex language and runtime

## Overview

Vex is a statically typed, logic-capable, reactive UI language compiled by a
Zig 0.17 compiler to LuaJIT 2.1 (GC64 / FR2) bytecode. Its north star is
complete typed plugins and UIs in `.vex` with no handwritten Lua.

Core design principles:

- **Strict, predictable types.** No Lua/JavaScript truthiness; conditions require
  `Bool`. Exhaustive `match` and checked optionals catch missing cases at
  compile time.
- **LuaJIT-native representation.** Flat tables, closures, interned strings, and
  saturating optional/error values avoid hidden metatables or wrapper objects.
- **Dual backend correctness.** `--emit ljbc` is the production bytecode dump;
  `--emit nvim` is a readable Lua differential oracle. Tests compare both.
- **Reactive data and lifecycle.** Reactive classes own state, computed `derive`
  reads, async work, and explicit `destroy()` teardown (currently expressed as
  stores; see the pre-M6 target below). Host resources are mounted and cleaned
  up deterministically.
- **Host-agnostic core.** Language constructs and `editor/std/` stay generic.
  Neovim-specific APIs live behind `editor/hosts/nvim/`.
- **Pure SVG visuals, explicit hosts.** SVG describes output; host declarations
  own windows, buffers, keymaps, autocmds, and commands.

Locked non-goals:

- no self-hosted Vex compiler in Vex;
- no GraphQL-like query language or keyword bloat;
- no generic model-checker VM or Lean backend;
- no custom VM or LLVM backend;
- no implicit truthiness, inheritance, subtyping, or metatable OOP; classes are
  explicit final reactive objects (pre-M6 reset);
- no two-way binding across the host boundary;
- no Neovim-specific syntax or built-ins in core Vex or portable `std/`.

## Modules and declarations

Source files use `.vex` and import through `use` paths (`./`, `../`, or package
names). Imports form an acyclic graph. Declarations may be exported for callers;
private bindings remain module-local.

Top-level forms:

- `const` — deeply immutable binding;
- `let` — mutable local binding;
- `struct` — flat record with optional field defaults;
- `enum` — unit, tagged payload, or backed enum (`Text` / `Number`);
- `function` — function, including static methods declared as `function Type.method(self: Type, ...)`;
- `extern` — typed boundary to a Lua module or C ABI shared library;
- `store` — reactive data store, optionally keyed;
- `view` — reusable component;
- `statusline`, `popup`, `panel` — Neovim host declarations;
- `test` / `async test` — colocated test blocks.

The pre-M6 reset replaces `store` with `class`, `view` with `component`, and
removes host declarations; see
[Classes and components](#classes-and-components-pre-m6-target) and
[roadmap.md](roadmap.md).

Close declarations and statement blocks with `end`. Braces still delimit
record and map literals, import lists and SVG interpolations. See
[grammar.md](grammar.md) for the productions.

## Values and control flow

Primitive types are `Number`, `Bool`, `Text`, and `Void`. `Error` is a first-class
error value. `T?` is an optional; nested optionals and `List<T?>` are rejected
because dense lists cannot contain `nil` holes.

Collections:

- `List<T>` is a dense 0-based list in Vex. `items[i]` is bounds-checked and
  traps on invalid indices; `items.get(i)` returns `T?`. Mutations require a
  mutable binding. `List<T?>` is forbidden.
- `Map<K, V>` is a hash map keyed by `Text`, `Number`, or a unit enum. Lookups
  return `V?`; invalid numeric keys such as `NaN` are guarded on writes.

Control flow:

- `if … then` / `elseif … then` / `else` are statements and expressions with strict `Bool`
  conditions.
- `if let x = optional then ... end` checks presence, including `false`, `0`, and
  empty text.
- `match value` uses `case pattern => result` arms and closes with `end`.
  Ordinary matches support alternatives with `|` and a shared `if` guard.
  Only unguarded arms establish coverage. A failed guard continues to the
  next arm. The compiler rejects unreachable arms and incomplete matches.
- `for item in list`, `for i, item in list`, `for k, v in map`, ranges
  (`0..n`, `0..=n`), and `while` loops support `break` and `continue`.
- Use `do … end` for a standalone block expression. Blocks are expressions when their final item is an expression without a
  trailing `;`.
- `defer call()` captures the callee and arguments when registered and runs on normal exit, `return`, propagated errors, `break`, and
  `continue` in LIFO order. `defer on_cancel do … end` registers async cancellation
  cleanup.

`const` bindings reject direct reassignment and direct mutation of read-only
store values. Mutation through an alias is tracked by issue `VEX-004` in
[issues.md](issues.md); do not rely on aliasing to bypass immutability in new
code.

## Errors

Fallible functions return `value, Error?` (or `Error?` when no value is
produced):

```vex
function read_config(path: Text) -> Config, Error?
  const raw, err = fs.read(path)
  if err != none then
    return none, err
  end
  const parsed = try parse_config(raw)
  return parsed, none
end
```

Rules:

- `return val, none` requires a non-optional value; `return none, err` requires
  an `Error`; unchecked mixed returns are compile errors.
- Callers must bind and check the error. `const cfg, _ = read_config(path)`
  keeps `cfg` optional rather than treating it as sound.
- Control-flow narrowing proves `err == none` or `err != none` and narrows values
  and errors accordingly.
- `try expr` propagates an error from a fallible function.
- `expr catch err do … end` catches a host/runtime failure and produces a
  fallback value or handler result. Use either `try` or `catch` on a call.

## Async and stores

`async function` and `await` run asynchronous work through the host scheduler.
`async test` participates in deterministic schedule testing. Awaitable externs
receive the declared arguments plus a completion callback; cancellation invokes
an optional cleanup function and ignores late completions.

A `store` owns reactive state:

```vex
export store Search
  state query: Text? = none

  async derive result(term: query, debounce: 30, cache: 8) -> Text
    return await lookup(term)
  end

  function refresh() result.invalidate() end
end
```

Store members:

- `state` — mutable reactive state;
- `derive` — synchronous derived value, recomputed atomically;
- `async derive` — keyed asynchronous value yielding `Async<T>` states (`idle`,
  `loading`, `refreshing`, `ready`, `failed`), with `debounce`, `cache`, and
  `keep_previous` options;
- `async` / `async(drop)` / `async (queue)` / `async(latest)` `function` — store actions
  with pending/error metadata and cancellation-aware task lifetimes;
- `on mount` / `on unmount` / event triggers — lifecycle and subscriptions;
- `timer` — reconciled host timer;
- `invariant "label" condition end` — dev/test invariant checked after commits
  and erased in release;
- `function` — synchronous actions.

Keyed stores take one immutable `Text` key: `store Session(id: Text) ... end`.
Each key has isolated state, subscribers, and lifecycle. The first subscriber
mounts the key; removing the last subscriber unmounts it and cancels pending
work.

Store actions publish atomically. Failed actions roll back state, derived values,
and notification counts; external side effects are not rollback-guaranteed.
Views may read stores but may not mutate store state directly.

## Classes and components (pre-M6 target)

The pre-M6 reset moves reactive ownership from stores/views to explicit classes
and components. Current `store`/`view` syntax above is the implementation being
replaced; [roadmap.md](roadmap.md) holds the full target contract.

### Declaration kinds

| Declaration                | Role                                                                                                                                                            |
| -------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `struct`                   | Inert data: fields/defaults only, literal construction, structural value semantics, no methods or lifecycle. Fixed slot layout; free functions handle behavior. |
| `class Name(args)`         | Explicit identity-bearing reactive object. Constructor arguments are immutable private fields.                                                                  |
| `component Name(props...)` | Render component over typed props and `Children`; render-local `state`, `derive`, `const`, `function` only.                                                     |

Methods belong to classes (and `extern`/`opaque` host types and built-ins); a
user-declared method on a `struct` is a compile error. Classes have no static
members: static constants are module `const`, static helpers module `function`, and a
shared reactive object is an explicit exported `const` instance composed at the
app/host root and destroyed by its owner.

Class members:

- `state` / `private state` — mutable reactive source of truth;
- `derive` / `private derive` — read-only computed formula (no setter);
- `async derive` — keyed async state machine over a `Text`/`Text?` state key;
- `function` / `async (...) function` — synchronous methods and async actions with
  `pending`/`error` metadata;
- `on destroy`, `timer`, `invariant` — lifecycle, timers, and dev/test checks.

There is no `self` parameter or `self.` qualification: members resolve in class
scope and nested closures capture the receiver. A read-only `self` value exists
only for passing the instance outward, and method values are not detached — pass
`function() client.refresh() end`.

### `state` versus `derive`

`state` is an assignable slot; `derive` is a cached formula whose setter does
not exist. State assignments batch at the action boundary, mark field bits
dirty, and recompute dirty derives topologically before observers are notified.
Derives are pure: they cannot assign state, call actions, or touch editor
effects. Their `read_mask`s are static for own fields and tracked per instance
for cross-instance reads. Same-class derive cycles are compile errors.

Why not all state or plain methods: manually maintained projections drift and
notify on every mutation instead of value changes; methods recompute per read
and carry no dependency mask or cache. A no-arg pure method read by render or
other derives is a derive that has not admitted it yet. Keep `state` for
independent inputs only: user intent, fetched payloads, timer/host facts, and
accumulated history.

`async derive` yields `Async<T>` states `.idle`, `.loading`,
`.refreshing(previous)`, `.ready(value)`, and `.failed(error, previous)`, with
`debounce`, `cache`, `keep_previous`, and `invalidate(key)`. Component-local
`derive` is a render-local binding evaluated fresh each render, with no cache or
subscription. `refresh.pending` and `send.pending` share the bit space with
state, so derivations such as `busy` work through ordinary dependency tracking.

### Identity, ownership, and subscriptions

Classes compare by reference and are not structurally copied, compared, or
JSON-encoded; a struct holding a class reference copies the reference. Owned
nested classes are destroyed by their owner; borrowed constructor/prop
collaborators are never destroyed by the borrower and must outlive it.

Construction activates an instance. `destroy()` is terminal and idempotent: it
runs own `on destroy` handlers, destroys owned children, cancels timers, extern
subscriptions, async actions, and async derives, ignores late completions, runs
`on_destroy` listeners once, and clears instance tables. Using a destroyed
instance is an explicit runtime error. Public `subscribe(function()) -> function()` and
`on_destroy(function()) -> function()` handles are idempotent and no-ops after destroy.

Subscribers and components never mount or destroy a class. Own-field derives
use static read masks; cross-instance reads in derives and component renders
record `(instance, bit)` edges that reconcile on re-evaluation and detach on
destroy or render unmount. Dirty propagation runs to a fixpoint through a queue,
recomputes derives topologically, and delivers one notification per changed
instance afterward; failed actions roll back atomically and propagate net
changes only. There are no global intern tables, weak-keyed caches, or
finalizer-only cleanup; dev/test leak accounting uses weak references only.

## Extern boundaries

`extern` binds typed Vex functions to existing Lua modules:

```vex
extern "agent_ui.permissions"
  function load_policy() -> List<Rule>, Error?
  function set_decision(id: Text, decision: Decision) -> Bool, Error?
  event policy_changed = subscribe("changed")
end
```

- `extern checked "module"` forces boundary validation; normal externs are
  checked in dev/test builds and trusted in release builds.
- `extern "c" "libname"` declares C ABI functions and opaque handles for Zig/C
  libraries. Native async work uses a host adapter to resume the event loop.
- Extern declarations support static/colon method syntax (`function Type.method(self: Type, ...)`),
  async functions, events, and `opaque` handle types.

## Views and hosts

Visual trees use SVG-shaped syntax:

- Document/vector tags: `<svg>`, `<g>`, `<defs>`, `<use>`, `<clipPath>`, `<rect>`,
  `<circle>`, `<line>`, `<path>`, `<text>`, `<tspan>`.
- Inputs: `<input value={...} debounce={ms} placeholder="..." prompt="..." on:change={...} on:submit={...} />`.
- Container tags contain child tags and control flow; text tags contain raw
  text, interpolations, and nested `<tspan>` tags. Raw text treats words such as
  `if`, `for`, and `match` literally; conditional or repeated children inside
  text use a `{expr}` interpolation such as a fragment
  `{<>if cond then <tspan>...</tspan> end</>}`.
- User-defined `view` components are referenced as UpperCamelCase tags.

Host declarations bind a view to runtime chrome:

- `statusline Name ... end`
- `popup Name(key: "...", command: "...", ...) ... end`
- `panel Name(position: "bottom" | "right", ...) ... end`

Views can declare local `state`, `derive`, `timer`, `on` triggers, functions,
and constants. Neovim mounting, buffer patching, extmarks, windows, timers,
autocmds, and keymaps live in `editor/hosts/nvim/` and `editor/std/`. The host
projects SVG/plans into buffers, including incremental line patching and
viewport-focused extmark painting.

## Runtime and memory model

Vex separates resource lifetimes into three tiers:

1. **Managed values** — `Text`, `List`, `Map`, structs, enums, closures, and
   stack-local values managed by LuaJIT GC and register allocation.
2. **Editor and reactive resources** — windows, scratch buffers, extmarks,
   autocmds, `vim.uv` timers, and store subscriptions mounted with
   compiler-owned mount/unmount scopes.
3. **Native FFI handles** — C/Zig library handles and OS resources released by
   deterministic `defer` or class destroy cleanup in the pre-M6 target (store
   unmount cleanup currently).

The production bytecode artifact is a single LuaJIT 2.1 little-endian FR2 dump.
It loads once, links minimal `core` runtime prototypes, and shares the
self-hosted Vex view runtime when views are used. See [backend.md](backend.md).

## Testing language contracts

`test "..."` and `async test "..."` blocks are colocated in modules and stripped
from production bundles, including test-only imports. `vex test` discovers and
runs them with automatic pure-LuaJIT versus headless-Neovim routing. Differential
testing runs both emitters with JIT on and off; `--rattle` replays async schedules
and injected faults. See [testing.md](testing.md).

## Current limits

`Json`, typed `json.decode<T>`/`encode`, user generics, semantic `std/ui` and
`<Flex>` tokens, native streaming Markdown, `for ... key` memoization, and
`vex --sandbox` are planned in milestone 6, not yet part of the language. The
pre-M6 reset from `store`/`view`/host declarations to explicit
`class`/`component` objects is also pending; see the target model in
[roadmap.md](roadmap.md), which tracks current status and migration work.
