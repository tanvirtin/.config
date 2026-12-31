# Vex compiler observability and verification plan

Stage 4 design contract. Nothing on this page claims a new flag, test run
or measured result. [Testing](testing.md) documents current commands and
[the specification](specification.md#review-gates) defines the new fixtures.
Extend the existing generator, differential runner, IR verifier and rattle
harness. Keep the shipping editor and its bundles outside experimental runs.

## O1 — First deliverable

Before implementing a new syntax feature, exercise the reporting path on
one passing current fixture and one deliberately invalid source. Start at
the compiler driver, lexer and parser. Each later stage adds its checks
alongside its implementation. Use a no-op sink for ordinary builds and
explicit per-compilation sinks for tests. No global collector.

A failing job must answer five questions from one report.

1. Which rule and smallest input failed under which configuration?
2. What was expected, what happened and which assertion decided that?
3. Where is the earliest observed disagreement, with source and parent events?
4. Which stages ran, failed, skipped or lack evidence?
5. How can the exact failure be replayed offline?

Example **synthetic** report for a defective recovery implementation.

```text
case D3.keyed.missing-end    seed 43    mode parse-only
expected MissingEnd at closing tag, loop and match spans, next function intact
actual   next function absent from recovered tree
first failed check  parse.recovery.trailing-declaration
last good check     lex.complete
location fixture 7 bytes [96,102)    related events 17, 21
emit skipped (invalid input)    prior bundle unchanged
replay manifest runs/43/manifest.json    evidence complete
```

“First failed check” identifies an observation point. Earlier unchecked
behavior can still be the cause. Report the last verified boundary and
the interval of uncertainty. Do not assign blame by timestamp alone.

## O2 — Trace and artifact contract

| Mode    | Capture                                                                              | Intended use          |
| ------- | ------------------------------------------------------------------------------------ | --------------------- |
| Off     | No trace buffers, formatting, file output or source instrumentation                  | Shipping path         |
| Summary | Phase outcomes, counts, durations, peak memory where measurable and failed invariant | Each CI case          |
| Focused | Selected rule, module, span, pass or task and causal predecessors in a bounded ring  | Local diagnosis       |
| Full    | Versioned snapshots, decision events and ordered schedule for an isolated fixture    | Reproducing a failure |

Use a versioned manifest and append-only JSON Lines events. Example event
for the same synthetic run, omitting timing because this is a logical trace.

```json
{
  "v": 1,
  "run": "43",
  "case": "D3.keyed.missing-end",
  "seq": 22,
  "phase": "parse",
  "kind": "check",
  "rule": "parse.recovery.trailing-declaration",
  "span": { "file": 7, "start": 96, "end": 102 },
  "parents": [17, 21],
  "expected": true,
  "actual": false,
  "status": "fail"
}
```

- Sequence numbers are unique and increasing per producer. Parallel producers
  also carry a producer ID. Cross-producer parents include that ID. Record
  logical scheduler steps separately from monotonic elapsed time.
- Source offsets are zero-based half-open UTF-8 byte ranges against a named
  source revision. Record original and synthetic spans for inserted tokens.
  Validate Unicode, CRLF and editor position conversion. Link token ranges
  to AST nodes, symbols, type decisions, IR operations and emitted PC ranges.
  Fused operations keep all origins. Eliminated nodes record the pass and
  reason. Never use an address as a stable identifier.
- Each stage starts and terminates with pass, fail, skip, timeout or crash.
  The supervisor marks interrupted streams incomplete. Record event counts,
  dropped ranges, byte caps, schema version and final status in a separate
  manifest. A missing required observation cannot pass. Show why a check was
  skipped. Optional unavailable counters are distinct from measured zero.
- Bound memory, nesting, output bytes, time and disk retention. Reserve room
  for the first failure and terminal summary. Surface overflow independently
  of the failing sink. Keep the primary compiler diagnostic if tracing fails.
  In evidence-required CI fail the evidence gate separately. Verify disabled
  tracing leaves output bytes, diagnostics and behavior identical.

## O3 — Stage checks and blame boundaries

| Boundary                   | Observe on demand                                                                                  | Independent check or comparison                                                                                                                                |
| -------------------------- | -------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Input and imports          | Module identities, revisions, dependency edges, cache hits and invalidations                       | Cold build equals warm build after edit, rename, deletion and restore. Reject private imports and report the cycle path.                                       |
| Lexer and parser           | Token kind and range, opener stack, recovery insertions and progress                               | Compare hand-labelled D3 spans. Every recovery consumes or pops. Preserve the next declaration. Format twice and compare normalized trees.                     |
| Types and checker          | Expected and actual type, inference origin, pattern coverage witness, related diagnostic locations | D1–D2 positive and negative twins. Enumerate small enum domains independently, including guards and alternatives.                                              |
| Ownership and control flow | Acquisition, transfer, escape, last use, registration, suspend and cleanup edges per exit          | D4–D5 owner graph and handwritten cleanup order. Check early returns, branch joins and partial initialization.                                                 |
| Lowering and optimizer     | Typed IR before and after each pass, rewrite reason, effects, block and instruction counts         | Run IR verification after lowering and every transformation in debug CI. Compare pass-disabled and pass-enabled observations. Bisect the first differing pass. |
| Bytecode and Lua           | Source maps, slots, upvalues, jumps, constants, byte sizes and runtime dependencies                | Verify operands, target boundaries, register limits and rollback on emission failure. Compare both backends to a separate expected trace.                      |
| Execution and host         | Ordered writes, origin, generation, task, claim, adapter entry, disposition, release and drain     | Compare S6 and G1–G4 with independent state machines, a fake host and mounted Neovim. Check real JIT trace creation for designated hot cases.                  |
| Editor and publication     | Check, formatter, language server and bundle revisions                                             | Apply unsaved edits and undo. Compare incremental diagnostics with clean analysis on identical bytes. Reject stale publication and preserve last good bundle.  |

Map these probes onto existing modules such as `compiler.zig`, `parser.zig`,
`lower*.zig`, `ir_verify.zig`, `optimizer.zig` and `backend/`. Logical
boundaries can share an implementation pass. Do not invent timings for
work that cannot be separated.

## O4 — Find failures the backends share

For each durable rule record a positive fixture, a near-miss rejection,
a boundary case and the independent oracle. A checker-only rule need not
execute. For runtime rules compare values, error identity, effect ordering,
notification counts and resource deltas. Normalize only irrelevant differences
such as addresses. Never sort a sequence whose order is under test.

- Generate valid typed programs and separately mutate one constraint at a
  time. Include malformed bytes, truncated input, deep nesting and repeated
  edits. Run with time, recursion, memory and process limits. Persist hangs
  and crashes as failures.
- Use a small independent evaluator for pure expressions and copying values.
  For host behavior use a table of allowed transitions independent of emitted
  code. Two backends agreeing after a shared lowering bug is insufficient.
- Generate semantics-preserving variants by renaming a fresh local, permuting
  disjoint unguarded enum arms or inserting a value copy before a nested write.
  Compare original observations. Do not reorder effects, guards or aliases.
- Cover zero, one and limit-adjacent sizes, constant and register boundaries,
  NaN, infinities, signed zero, empty and non-ASCII strings. Specify the
  comparison per operator. Compare floating-point sign where observable.
- Enumerate short schedules to a declared depth, then sample longer seeded
  schedules. Report explored transitions, depth and unvisited edges. Inject
  one fault at each reachable acquisition, allocation, suspension, cleanup,
  acknowledgement and publication boundary before combining faults.
  Identify a fault by operation and occurrence. A fault that never fires
  cannot count as coverage.

## O5 — Runtime fault matrix

| Fixture              | Perturbation                                                                            | Required evidence                                                                                     |
| -------------------- | --------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- |
| D5 construction      | Fail each acquisition, then fail one cleanup                                            | Reverse release of acquired prefix, primary error preserved, no repeated release                      |
| G1 identity          | Edit, filter, replace, rollback and deliver a stale token                               | Exact selection and focus matrix, zero stale capture reads                                            |
| G2 authority         | Revoke before claim, reenter at adapter entry, throw after acceptance                   | Zero or one send according to claim order, no restored grant or automatic retry                       |
| G3 startup           | Enqueue before throwing, timeout, duplicate and stale acknowledgement                   | Inert callbacks, quarantined capacity, matching release plus acknowledgement exactly once             |
| G4 feedback          | Branch, yield and delay a correlated echo alongside a fresh input                       | Same committed prefix across tick budgets, bounded attempts, independent input runs, cleanup finishes |
| Latest search        | Synchronous success or cancellation before hook, obsolete completion and double destroy | One terminal outcome, no stale publication, cancellation hook runs only if owed                       |
| Production isolation | Interrupt bundle write or fail a verifier                                               | Last good artifact intact, no test or trace dependencies in production output                         |

Follow [Draft 09](runtime.md) for warm baselines, live counts before GC,
weak references and timing. Use a failing allocator for compiler allocations
and an independent fault injector for host operations. A process crash test
uses a supervisor. A panic cannot be expected to execute language cleanup.

## O6 — Replay, reduction and privacy

Capture the exact compiler revision and local patch digest, tool versions,
target, JIT mode, pass configuration, fixture digest, generator version,
seed, observed schedule, injected faults, limits and oracle revision.
Emit the actual invocation and a working directory relative to the repo.
A seed alone cannot reconstruct a changed generator or interleaving.

1. Replay the original in a clean isolated process with a fake clock and
   recorded host inputs. A replay cannot grant authority, send or mutate the
   user's editor. Refuse mismatched inputs or mark the attempt non-equivalent.
2. Preserve the original. Reduce declarations, expressions, values, events
   and scheduler steps while preserving the same rule, trigger and failure
   signature. Reject a reduction that turns a runtime failure into a parse
   error or skips the injected fault.
3. Report reproduced, intermittent or unreproduced with run counts. Keep a
   flaky failure visible. Promote the minimized fixture with its independent
   expectation to the permanent corpus before closing the bug.

Default logs contain opaque IDs, relative positions and allow-listed fields.
Never record credentials, environment dumps, editor text or host payloads
by default. Restrict full snapshots to synthetic fixtures or explicit local
capture. Keep sensitive artifacts local, access-controlled and expiring.
A digest identifies inputs but cannot reconstruct them. Mark unavailable
private inputs as a replay limitation. No automatic upload.

## O7 — Prove the checks work

| When        | Required work                                                                                                                                                   |
| ----------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Each change | Existing fast tests, changed-rule twins, schema validation, fixed seeds, clean versus warm analysis, trace-off parity                                           |
| Merge       | Existing [Vex suite](testing.md), architecture checks, both backends and JIT modes where supported, headless and mounted cases, replay and production isolation |
| Scheduled   | Rotating recorded seeds, bounded exhaustive schedules, allocation failures, long churn, mutation testing and isolated performance runs                          |

Maintain a matrix keyed by rule, fixture, backend, JIT mode and host.
Distinguish pass, fail, skipped, unsupported and missing evidence. Publish
branch coverage, rule coverage, fault sites exercised versus reachable,
schedule coverage, mutation kills versus applicable mutants and replay rate.
Report denominators and exclusions. Missing required cells block the affected
slice. Coverage percentages alone never establish correctness.

Inject known defects into disposable test builds. Remove a release, swap a
comparison, erase a generation check and omit a diagnostic. Each designated
oracle must fail for the intended reason. Exercise the reporter with a full
disk, truncated stream, reordered events, missing parent, duplicate sequence,
unknown schema and secret canary. Require detectable evidence loss and zero
canary leakage. Run trace-off, summary and full modes on the same schedule.
Measure elapsed time, peak allocation, trace bytes and event drops separately.
Establish budgets from repeated baselines before setting regression thresholds.

## Delivery order

1. O1 and O2 with D3, a diagnostic golden, corrupted trace and replay test.
2. D1–D2 and pattern coverage with independent typing expectations.
3. D4–D5 with owner graphs, allocation failures and cleanup assertions.
4. IR and backend lineage, differential execution and pass isolation.
5. Scheduler and host instrumentation with G1–G4, repeated teardown and
   mounted parity. Keep all earlier gates running.

Every step lands with its assertions and failure reporting. No new command
line interface or CI job is implemented by this plan.
