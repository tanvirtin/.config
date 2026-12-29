# Vex correctness and Lua reduction

Proposed implementation order after `04e1623`. The goal is to write, test, package
and reload a complete plugin in Vex. LuaJIT remains the execution engine. Plugin
authors should need zero handwritten Lua, including for host registration.

## Baseline

At this revision both Zig compiler tests, 14 headless differential scenarios and
the four-module production bundle verification passed. The five probes below
still fail the proposed contracts. Run them against each backend independently.

Loading the 145,431-byte production bundle under headless Neovim called global
`load` four times with byte-identical 32,683-byte Lua strings. Count calls and
source bytes separately from artifact bytes. Deduplicating three copies would
remove 98,049 bytes of repeated input to the parser. Measure actual size and
latency after implementation.

## 1. Make the failures reproducible

Add a single `zig build test-vex` entry point. Run compiler tests, semantic
fixtures, headless differential tests, bundle verification and loader tests.
Use a temporary dist directory, an isolated Neovim process and the just-built
compiler. Keep the installed editor and user cache untouched. Fail explicitly
if required integration dependencies are missing. Keep parser installation
separate from the compiler-only test target.

Each fix starts with a failing test and lands with the test green. Put Vex
sources in standalone fixture files. Use Zig for case generation and expected
results, with a small shared Neovim driver for host observations. Avoid
duplicating test logic in each backend. Assert expected values, type, return
arity, diagnostics, events and cleanup before comparing backends. Represent
expected nil explicitly. The current `assert_same` skips that expectation.

| Probe | Current outcome | Acceptance test |
| --- | --- | --- |
| `const xs = [10,20]` then `xs[i]` in a Number function | 0.5 returns nil on both targets. NaN returns nil on Lua and traps on bytecode | Checked indexing traps at the Vex source line on both. Optional lookup returns none. Invalid writes leave the list unchanged. |
| `state subscribe: Number = 1` then assign 2 | Reads a function, then overwrites subscription support | Reads 1 then 2. Subscribe and unsubscribe still work. |
| `state xs: List<Number> = [1]`, `derive n: Number = xs.len`, then `xs.push(2)` | Length 2, n 1, zero callbacks | Length 2, n 2, exactly one callback observing both values. |
| Set a to 42, then read past list end inside one action | Failed action publishes 42 | Proposed rollback preserves the original value, derived values and notification count. A subsequent valid action succeeds. |
| Load identical statusline twice with separate `dofile` calls. Activate A, activate B, stop A, stop B | Stopping A restores the original statusline too early | B remains functional after A stops. B restores the original exactly once. Check actual rendered text and resource ownership. |

## 2. Fix language guarantees in dependency order

1. Define one index contract in the spec and typed IR. Check finite, integral
   and in-range before conversion to Lua's one-based slot. Cover reads, writes,
   compound assignments and get. Evaluate index expressions once. Defer a new
   integer type until these semantics are stable.
2. Split store data, actions and private control state. Give compiler-resolved
   fields independent slots. Move host subscription access to a separate
   control handle and migrate the existing Lua bridge and tests together.
   Test user names such as subscribe, mount, _dirty and Lua keywords.
3. Track writes through collection operations. Use copy-on-write drafts for
   store-owned collections. Until alias tracking is sound, reject mutations
   through escaping aliases and mutable extern arguments with a source diagnostic.
   Test nested records, lists, maps, helper calls and derived dependencies.
4. Specify action failure before implementing rollback. Proposed default is
   one draft per outer action, nested actions join it, reads see pending writes,
   and derives read a consistent snapshot. A thrown error or propagated failure
   discards the draft. A handled error can recover. Publish once after successful
   validation. Subscriber errors occur after commit and must not skip cleanup.
   External effects cannot be undone. Keep them outside rollback guarantees.
5. Give each host a registry entry shared across module loads with an instance
   token and an original-value snapshot. Track buffers, windows, timers,
   subscriptions, commands, keymaps and autocmds. Ignore stale callbacks and
   make disposal idempotent. Preserve unrelated changes made by the user.
6. Stage reload before replacing the active instance. Validate all host
   descriptors, stage resources, transfer ownership and retire the old instance.
   Journal reversible changes for names that cannot coexist. Fail activation
   visibly and restore the old instance if any host fails. Today
   `ui/vex.lua` swallows individual activation failures. Include removed and
   renamed sources in cache invalidation through a dependency manifest.

## 3. Reduce Lua with measurable boundaries

| Step | Implementation | Exit criterion |
| --- | --- | --- |
| Share runtime code | In the bytecode bundle root compile one factory and pass it to module initializers. Keep mutable module state separate. Preserve standalone output. | One runtime source load per production bundle, independent store instances and unchanged behavior in any module order. |
| Remove host lists | Emit an activation manifest from exported hosts. Let the loader consume metadata, including explicit activation policy. | Adding a popup needs only a Vex file. No new Lua module names or registration edits. |
| Specialize | Compute required helpers from reachable IR across all exported roots. Split pure logic from editor calls. | Pure computation loads no host runtime. A statusline omits popup, input, timer and FFI support when unused. |
| Move logic to Vex | Port pure projection, formatting and store logic one unit at a time to a Vex standard library compiled by the existing compiler. Keep bootstrap acyclic. | Each port deletes its old production Lua implementation and passes independent semantic fixtures. |
| Minimize the bridge | Expose typed Neovim capabilities for editor calls and callbacks. Keep packaging, ABI checks and host-specific glue small and audited. | Track handwritten production Lua, embedded Lua strings, runtime source loads, bytecode bytes and per-plugin Lua separately. |

Keep generated Lua as a test reference while it finds discrepancies. Count
moving Lua into Zig strings or shipping it precompiled as packaging changes,
not source reduction. Measure cold load, activation, steady-state render,
allocations and teardown separately. Compare median and p95 on the same host.

## 4. Systematic test coverage

Exhaust bounded domains and publish the number of combinations executed.
Arbitrary programs and event histories are unbounded. Use deterministic
generation and shrinking for the rest.

- **Indices** — cross both backends, empty/single/multiple lists, read/get/write,
  and negative, zero, last, length, fractional, NaN and both infinities.
  Include false and empty text so truthiness cannot mask a correct result.
- **Types and control flow** — positive and negative fixtures for narrowing,
  unions, optional payloads, value/error coupling, defer order, closures,
  break/continue and return. Check diagnostic kind, file, line and column.
- **Stores** — compare each step with a simple independent Zig snapshot model.
  Enumerate short traces of writes, pushes, pops, nested actions, failures,
  subscriptions and disposal. Include diamond dependencies and reentrancy.
- **Hosts** — model legal transitions and exhaust short sequences of activate,
  reload, fail, close, fire timer, unsubscribe and deactivate. Drive longer
  histories with seeded generation. Inject failures at every acquisition step.
  Verify resource counts return to baseline after scheduled callbacks drain.
- **Packaging** — cross standalone/bundle, reordered modules, shared imports,
  cycles, missing exports, file deletion, cache hits and incompatible bytecode.
  Check the same store imported twice has the specified identity.
- **Backends** — run hot loops with JIT enabled and disabled, exercise register,
  constant and branch boundaries, Unicode byte offsets and source locations.
  Isolate generated cases in subprocesses with timeouts. Record tool versions.

Run small exhaustive matrices and saved regressions on every change. Use
pairwise coverage across unrelated dimensions and a larger scheduled run for
deep traces. Print the seed, minimized source, event sequence, compiler revision
and replay command on failure. Promote every minimized failure to a permanent
fixture. Periodically inject known faults to verify the suite detects them.

## Release demonstration

From a clean checkout, build the four shipped modules, add a fifth plugin with
only Vex source, reload it repeatedly, introduce a compile error and an
activation error, then recover and unload. Require correct behavior throughout,
zero leftover resources and zero handwritten Lua changes. Publish coverage and
size measurements beside the baseline before pursuing more language features.
