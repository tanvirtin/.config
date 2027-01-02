# Working on the Vex redesign

Start with [Resume here](ledger.md#resume-here). This guide explains how to
split work, make decisions and prove a change. The ledger records the current
phase, scope, owners and evidence. A later phase described here is not an
instruction to start it today.

## Design direction

Aim for a language in which someone reading a small function can tell what
changes, who owns the work, how it fails and when it stops. A reviewer should
be able to answer those questions without reading the generated Lua.

- **Make ordinary code short.** Start with the complete calling code and its
  error path. Remove an abstraction if its only client immediately undoes it.
  Try an existing expression or library function before adding syntax.
- **Make sharing visible.** Test each proposed copy rule with a retained old
  value, a nested write and a class reference. Show explicitly which changes
  the caller observes. Separate data identity, object identity and row keys.
- **Keep effects identifiable.** For each operation name the state it can
  write, work it can start, point at which observers can see results and
  cleanup authority. Include failure halfway through acquisition.
- **Give rendering a small job.** Exercise one client through two components
  and a headless test. Changing the host surface should leave application
  behavior intact. Keep editor primitives and host capability checks outside
  portable language features.
- **Keep implementation choices reversible.** A dependency mask, table layout
  or copy strategy needs evidence. Avoid turning it into a user-visible rule.
  Keep the Zig compiler, production LuaJIT bytecode and readable Lua comparison
  backend aligned with the [architecture constraints](roadmap.md#architecture-constraints).

Use three running examples throughout the drafts. A filtered permission
change tests data identity and snapshot isolation. Two panels sharing a
client test ownership and subscriptions. Overlapping searches followed by
teardown test cancellation, stale results and host cleanup. Add a fourth
example only when it exposes a different failure or simplifies the design.

## Coordinate concurrent work

One person or agent coordinates the current batch. A solo contributor handles
both coordination and execution. Check live sessions, modified buffers,
`git status --short` and the ledger before assigning files. A clean Git diff
can miss unsaved buffers and new files. Separate worktrees can miss uncommitted
drafts. Confirm that each worker can read the same inputs before starting.

1. **Choose a baseline.** Record the commit, relevant dirty files and the
   exact draft sections being used. For moving inputs include a saved content
   digest or a shared snapshot. A commit hash alone cannot identify dirty work.
2. **Assign a bounded outcome.** Add one row per worker under active work in
   the ledger. Give each writable path one owner. The coordinator owns the
   ledger, index, roadmap, shared registries and final integration unless
   explicitly reassigned. Workers return proposed edits to these files.
3. **Confirm the assignment before writing.** A row communicates intent and
   provides no filesystem lock. If ownership is unclear, inspect and report
   findings while the coordinator resolves overlap. Keep independent work moving.
4. **Separate output paths.** In a shared checkout serialize commands that
   regenerate bundles, compiler binaries, snapshots or runtime assets. Run
   timing experiments alone on an idle machine. Independent read-only audits
   can continue elsewhere. Never restore a baseline over another writer's work.
5. **Reconcile before integration.** Recheck inputs and live buffers. If a
   dependency changed, list the affected examples and rerun their checks on
   the combined tree. Preserve the earlier proposal and record why it changed.
6. **Release ownership.** Return the handoff below. The coordinator records
   the result and removes the active row. For an interrupted session, inspect
   its partial work and confirm it has stopped writing before reassigning.

### Assignment template

```text
Work ID / session / phase
Outcome and explicit exclusions
Baseline commit, dirty inputs and relevant section or digest
Writable paths and shared outputs to avoid
Upstream assumptions and unresolved choices
Observable cases and checks required
Return findings to / integration owner
```

### Parallel work available during design

Claim work through the [ledger](ledger.md#resume-here). Follow the
[delivery order](observability.md#delivery-order) for Stage 4. The coordinator
owns shared interfaces and integration. Each role needs an assigned path.

| Role              | First isolated slice                                                              |
| ----------------- | --------------------------------------------------------------------------------- |
| Compiler author   | Route bounded events to a per-compilation sink. Keep the shipping path unchanged. |
| Fixture author    | Hand-label D3 opener and recovery spans independently of parser output.           |
| Evidence reviewer | Test truncation, invalid parent IDs, redaction, replay and disabled-mode parity.  |
| Integration owner | Verify existing commands and production bundles before enabling any new gate.     |

If a decision needs a later draft, mark the dependency and compare alternatives
on both sides. Do not silently decide it in a downstream example.

### Prevent conflicting specifications

| Question                | Where to look or record it                                                                                                   |
| ----------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| What runs today?        | [Language](language.md), [grammar](grammar.md), current source and a reproduction. Log discrepancies in [issues](issues.md). |
| What do we intend?      | [Roadmap](roadmap.md), then the linked draft for the precise operation. Label unresolved examples as provisional.            |
| What has been accepted? | Dated ledger decision with scope, rationale, authority and superseded decisions. Draft completion alone leaves it proposed.  |
| What proves it?         | Named fixtures, commands, versions and results in the handoff. Link measurements in [benchmarks](benchmarks.md).             |

If two drafts disagree, reduce the conflict to one example with two possible
outputs. For example, assign a list to a local, change a field and inspect the
original. Show how each outcome affects cursor reuse and rollback. Have the
coordinator resolve the shared rule with the user when intent is ambiguous.
Update the owning draft first, then references, cases and ledger together.
Keep a single normative definition per operation. Cite it from later drafts.

## Carry a decision into code

Give each behavior a durable identifier such as `01.snapshot.nested-write`.
Keep it through renames. A compact record in the owning draft is enough.

```text
ID and status
Current behavior and source location
Proposed source example and observable result
Invalid example, diagnostic location and recovery
Rejected alternative, reason and migration impact
Fixtures or planned checks, both backends, host boundary if any
Unresolved dependencies and decision history link
```

For example, `01.snapshot.nested-write` starts with B allowed and A hidden.
Retain the original list and activate visible B. Expect only B to become ask,
the old B to remain allowed, and one notification with count zero. Remove B
and replay the captured activation. Expect no write and no notification.
Check the data operation headlessly and the filtered action through the host.
The second check catches a wrong row index even if copying is correct.

When implementation begins, use a vertical slice per behavior.

1. Write the expected result independently. Capture the current failure or
   unsupported syntax. Add a negative case and a neighboring valid case.
2. Trace tokens, parser, formatter, checker, IR, verifier, both emitters,
   runtime, LSP and host adapters. List affected layers. Leave unrelated
   layers alone. Put each semantic check at the earliest layer with the facts
   to decide it. Avoid copying checker policy into individual emitters.
3. Implement the simplest correct path in isolation. Compare both emitters
   to the expected result, including ordering, errors and cleanup. Agreement
   between two backends sharing a defective lowering can conceal a bug.
4. For changes in meaning, inventory existing call sites. In particular,
   today's mutable `let` and aliased cursor updates need explicit migration.
   Reject ambiguous legacy usage or give it a reviewed conversion path.
5. Reconcile reference docs, grammar, fixtures, editor tooling and migration
   notes before declaring the behavior implemented. Mark verified only for
   the combinations actually run. Keep broad migration behind the reset gates.

### Acceptance gate: one canonical spelling

Before declaring a construct implemented, pass this gate:

1. Give each construct one canonical spelling. Reject parallel shorthands
   unless they carry distinct semantics.
2. Label every legacy parser path migration-only and pair it with a deletion
   test. Do not leave a permanent switch or dual syntax.
3. Keep ordinary `defer call()` distinct from `on_cancel`; do not treat
   cancellation registration as a defer alias.
4. Keep `try` propagation distinct from local `catch`, with separate
   diagnostics and coverage.
5. Document any registration-time argument evaluation gap and add targeted
   verification before claiming the behavior covered.

## Optimization loop

Start with one falsifiable statement, for example “a one-row edit rebuilds
all rows because projection loses the stable key.” Decide what measurement
would disprove it. Keep a reference path and fixed expected output.

1. **Establish a baseline.** Record source state, hardware, OS, Zig and
   Neovim versions, build mode, JIT mode, workload size, data distribution,
   warmups, sample count and seeds. Isolate compile, load, first render and
   steady updates. Compare the same phase on both sides.
2. **Find the work.** Count calls, allocations, copies, emitted instructions,
   render visits or live resources in a diagnostic run. Check a small input,
   a typical one and a stress case. Double the input while holding visible
   rows fixed to separate viewport work from whole-document work.
3. **Change one cause.** Prefer removing repeated work before adding caches.
   Give every cache a key, invalidation rule, bound and release point. Keep
   instrumentation consistent across comparisons. Time without heavy tracing.
4. **Validate first.** Compare values, diagnostics, observable ordering,
   render output and resource ownership. Replay failures with the same seed.
   Reduce a failure to a fixture before trying a second optimization.
5. **Measure again.** Alternate baseline and candidate runs where practical.
   Keep raw samples. Report medians and spread, plus tail latency when sample
   count supports it. Include absolute units and baseline variation. Separate
   cold processes from warmed loops. Repeat inconclusive results or report
   uncertainty. Avoid claiming a win inside measurement noise.
6. **Decide.** Keep a change when the target improves reproducibly and the
   safety checks and relevant budgets hold. Report regressions in compile
   time, code size, memory and other workloads. Drop added complexity with
   no measured benefit. Preserve useful negative results in the handoff.

### Experiments in suggested order

| Path            | Vary and measure                                                                                                                        | Candidate change                                                              | Guard against                                                                                            |
| --------------- | --------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| Value updates   | Grow a list by pushes, then edit one nested field with zero, one and many retained snapshots. Count copied elements and retained bytes. | Preallocate builders, then attempt storage reuse when uniqueness is proven.   | Aliases crossing externs, closure captures, stale snapshots and quadratic builders.                      |
| Reactive graph  | Compare a chain, fan-out and diamond. Count recomputations and callbacks for unchanged, changed and rejected writes.                    | Batch writes and propagate changed fields only.                               | Mid-transaction observations, lost invalidations, cycles and listeners retained after switching sources. |
| Async lifetime  | Vary response order, cancellation points and owner disposal. Count jobs, handles and accepted completions.                              | Cancel obsolete work early and check liveness at publication.                 | Late success or failure overwriting a newer result, double release and dangling pending flags.           |
| Projection      | Append a token, scroll one row, reorder, filter and change theme. Count visited rows, allocations, host calls and frame time.           | Reuse unchanged keyed rows, batch updates and limit painting to the viewport. | Stale hit targets, wrong keys, lost local state and hidden full-list scans.                              |
| Compiler and VM | Separate checker, emission, bundle size, cold load and hot execution. Inspect hot trace aborts.                                         | Remove redundant closures or table construction on a measured path.           | Changed evaluation order, source locations, bytecode limits and JIT-off regressions.                     |
| Host startup    | Time cold bundle load separately from full editor startup and MCP readiness.                                                            | Defer optional initialization with measured first-use cost.                   | Moving the delay to the first action or losing the loader in child Neovim.                               |

### Leak and failure loop

Draw the ownership graph first. Include closures, subscriptions, timers,
queued callbacks, foreign handles and reverse dependency edges. Mark every
acquisition, release, borrowed edge and partial initialization failure.

Warm up once and record idle counts. Repeatedly construct, attach two
observers, start work, detach one, switch dependencies, destroy the owner
twice and deliver late completions. Inject failures after each acquisition.
Drain the scheduler with a bounded timeout and report pending work on timeout.
Compare live counts with baseline **before** forcing GC. Then drop test-owned
references, collect and check weak references and retained memory across
successive batches. Track host handles independently of the Lua heap.

For a growing count, shrink to the first leaking cycle. Identify which owner
still reaches the object and which exit skipped cleanup. Fix that release
path and add a regression case. A heap plateau can hide a leaked handle.
Allocator high-water marks alone cannot establish a leak either.

## Verification and handoff

Run from the repository root. Pick checks for the phase. The full
[verification gates](roadmap.md#verification-gates) remain the integration
reference. [Testing](testing.md) explains prerequisites and fixture placement.

```sh
# Compiler and conformance
(cd engine && zig build test-vex)

# Existing scheduler stress fixture, after building the current CLI
engine/zig-out/bin/vex test --rattle 500 --differential engine/tests/lang/vex/rattle.vex

# Run separately on an idle machine
(cd engine && zig build bench)
(cd engine && zig build bench -Dstrict-jit=true)
```

The scheduler fixture covers its own cases. Add the new behavior to a
fixture before claiming coverage. Replay a failing seed with
`--rattle-seed N` and the same inputs. Use the roadmap startup procedure for
host changes. Check `-u NONE` children, MCP initialization and tool discovery
when changing loaders. Keep hard thresholds in the roadmap or harness.

For design-only work, inspect examples against real callers, check relative
links, headings, code fences and whitespace, including untracked drafts.
State explicitly which examples have no executable coverage yet.

```text
Work ID, owner and baseline
Files changed, outputs generated and unrelated changes left intact
Decisions proposed or accepted, alternatives and dependencies
Expected versus observed behavior and remaining discrepancies
Commands run, outcomes, failing seeds and unrun checks with reasons
Measurements, sample location, tradeoffs and keep/drop recommendation
Open risks, ownership released and one concrete next action
```
