# Vex redesign ledger

## Resume here

**Stage 3 design pass complete. Stage 4 has not started.**
[D1–D5](specification.md#review-gates) settle optional inference, function
results, parser recovery, bounded registration and fresh ownership transfer.
[G1–G4](review.md#second-independent-review) remain mandatory behavior cases.
The designs have no executable verification yet.

**Next — isolated compiler evidence and recovery slice.** Claim the row.
Read the [observability plan](observability.md) and [current tests](testing.md).
Start with O1–O2 and one existing positive and negative fixture. Prove
trace-off parity, evidence corruption detection and replay before adding
the isolated D3 missing-end fixture. Keep the production parser, editor
and bundles operational. Record actual commands and results here.
No further design blocker is known for this first slice.

**Parked implementation backlog.** Preserve the opt-in [VEX-004 audit](issues.md#vex-004--mutable-local-can-change-immutable-parameter),
direct branches and arithmetic optimizations. Revisit cycle-safe forwarding
summaries, externs and indirect escapes during implementation. Keep audit
findings distinct from ownership guarantees. Defer compiler edits, optimization
experiments and application ports until their [roadmap stages](roadmap.md#pre-m6-language-reset).

## Active work

Use the [agent guide](agent-guide.md) for assignments, dependencies,
verification and optimization loops. The next task above is available until
claimed. A proposed split in the guide does not assign work.

| Work ID | Owner / session | Baseline and inputs | Writable paths | Shared outputs and dependencies |
| ------- | --------------- | ------------------- | -------------- | ------------------------------- |
| —       | none            | —                   | —              | —                               |

## Design sequence

| ID  | Status | Scope and unresolved decision                                                                                                          |
| --- | ------ | -------------------------------------------------------------------------------------------------------------------------------------- |
| 00  | Draft  | [Memory and lifetime guarantees](memory.md). Direction accepted. Transfer and cleanup details remain open.                             |
| 01  | Draft  | [Values and changes](values.md). Immutable local `let`, writable `var`, class identity. Review migration cost and escaping references. |
| 02  | Draft  | [Types and collections](types.md). Named shapes, absence and lookup. Resolve checked indexing versus proof of bounds.                  |
| 03  | Draft  | [Functions, closures and errors](functions.md). Review `!T?`, host adaptation and capture rules.                                       |
| 04  | Draft  | [Ownership](ownership.md). Borrow escape and reverse cleanup.                                                                          |
| 05  | Draft  | [Reactivity](reactivity.md). Atomic publication and edge switching.                                                                    |
| 06  | Draft  | [Async](async.md). Review cancellation outcomes and draining.                                                                          |
| 07  | Draft  | [Components, events and lifecycle](components.md). Use G1 for identity and selection.                                                  |
| 08  | Draft  | [Modules and hosts](hosts.md). Review capability types and registration lifetimes.                                                     |
| 09  | Draft  | [Memory and runtime](runtime.md). Measurement plans remain unrun.                                                                      |
| 10  | Draft  | [Library and application idioms](idioms.md). Review missing-ID behavior.                                                               |

## Decision history

### 2026-12-30 — h6

- **Direction from the user.** Redesign first, then optimize in isolation,
  verify safety and resource cleanup, reintegrate one feature and evaluate
  rewrites. The permissions panel is the proposed pilot. The existing
  [class and component design](roadmap.md#target-class-and-component-model)
  supplies examples to challenge during review.
- **01 proposed.** Give data value semantics and classes reference identity.
  The [aliasing issue](issues.md#vex-004--mutable-local-can-change-immutable-parameter)
  makes rollback unsafe today. A change to copying also breaks implicit
  cursor updates. Keep that issue open until both backends pass fixtures.
  Keep today's local spellings as an alternative during review.
- **Pilot finding.** The [filtered action](../../editor/plugins/permissions.vex#L79)
  passes a visible index to the full list. Exercise a hidden first row and
  a stale activation. Stable IDs are proposed. Production code is unchanged.
- **02 proposed.** Replace positional icon lists with a named value. A
  missing map key and a malformed present list take different paths.
  See [the example and cases](types.md). No runtime reproduction yet.
- **Verification scope.** Documentation checks only for drafts 01 and 02.
  Examples are acceptance criteria. Compiler fixtures, performance baselines,
  leak checks and pilot parity are outstanding. Earlier MCP startup checks
  cover the existing launcher only. Retain child Neovim and MCP discovery
  checks when changing bundle loading.

### 2026-12-31 — h6

- Added the [agent guide](agent-guide.md) and linked it from the documentation
  index and repository instructions. One coordinator records shared decisions
  so concurrent workers can write separate drafts without merging ledger edits.
- Drafts 03–05 can proceed in parallel with explicit assumptions. Resolve
  shared callback and teardown rules before finalizing dependent drafts.
- Defined evidence for optimization, resource checks and handoffs. These
  are experiment plans. No implementation or benchmark run in this docs pass.
  Next task remains draft 03. No assignments outstanding from this session.

### 2026-12-31 — h6, syntax study A

- [Blocks, patterns and errors](syntax.md) explores Lua-style `end` blocks,
  exhaustive destructuring with guards and alternatives, and Zig-inspired
  failure propagation. The request was exploratory. No syntax was accepted.
- Compared the permissions action, current grammar and error-pair examples.
  Check delimiter cost, reserved words, optional patterns and host traps in
  draft 03. Examples have no compiler coverage. No implementation changes.

### 2026-12-31 — h6, syntax direction and draft 03

- User approved proceeding with [end blocks, exhaustive matching and explicit
  fallibility](syntax.md). This supersedes the study's exploratory status for
  those three directions. Exact spellings and detailed semantics remain open.
- Added [draft 03](functions.md) against d16eb81 and local drafts 01–02.
  Compared error pairs, deletion exceptions and a queued timer callback.
  Prefer a fallible signature to distinguish successful absence from failure.
- Documentation only. Check links, anchors, fences and whitespace. Parser,
  backend and cleanup cases await implementation. Released h6 ownership.
  Next task is draft 04.

### 2026-12-31 — h6 coordinating native DeepSeek workers

- h7 drafted ownership and h8 drafted reactivity. h6 stopped h8 after its
  saved draft and reconciled teardown, rollback and diamond examples.
- h9 safety review raised queued callbacks and cleanup failures. Keep destroy
  idempotent. Revocation precedes cleanup and remaining releases still run.
- h10 syntax review raised optional matching. The existing describe example
  already handles failure with catch before matching the optional result.
  Signature spelling remains provisional.
- Baseline d16eb81 plus local drafts. Design only, no compiler fixtures run.
  Check links, fences and whitespace. Roles released. Next task is 06.

### 2026-12-31 — Native harness study coordinated by h6

- h12 traced the existing harness and h13 reviewed protocol risks. h6
  reconciled examples in [the study](harness.md). Test stop, late approval
  and replay before integrating. The proposed replay is unexecuted.
- h6 stopped h11 after repeated searches and wrote [draft 06](async.md)
  using the existing async derive and host registration paths. No workers
  remain assigned. Examples await both backends. Next task is 07.

### 2026-12-31 — h6, runtime direction

- User requested room for systems programming alongside the SVG client.
  Added [one language across runtimes](roadmap.md#one-language-across-runtimes)
  as an exploration for drafts 07–09. Keep headless operation independent
  of rendering. No backend or memory model selected.
- Design only. The two-host replay and bounded decoder remain future checks.
  Next task remains draft 07.

### 2026-12-31 — h6, immediate target

The user prioritized Neovim on LuaJIT. This narrows the preceding runtime
exploration. Draft 07 remains next. Validate the design against the Neovim
harness before considering another host or native backend.

### 2026-12-31 — Borrow checker source audit

Native DeepSeek h14 reviewed Rust, h15 Hylo and h16 Move. h6 cross-checked
the [pinned evidence](borrow-audit.md) and compared Polonius. The Move example
copies a reference. It cannot decide Vex value copying. Keep host revocation
separate from static lifetime analysis. Sources and fixtures inspected only.
No upstream tests run. All workers released. Draft 00 remains a proposal.

### 2026-12-31 — h6, memory direction

The user agreed to ownership, escape analysis and value semantics on
LuaJIT. Defer general exclusive borrowing. [Draft 00](memory.md) proposes
the compiler and runtime split. Transfer on return remains open. No code
or tests implemented. Continue with draft 07.

### 2026-12-31 — First compiler slice, d16eb81 plus workspace edits

h17 implemented CLI plumbing, h18 drafted compiler tests and h19 reviewed
alias tracking. h6 integrated lowering and extended coverage for projections,
captures, shadowing and collection operations. All workers released.
The audit is opt-in because existing code relies on shared mutation.

- `zig build`, `zig build test-vex test-unit` and formatting checks passed.
- `vex check --json --root editor` passed. Adding `--audit-aliases` reported
  20 files including the plan panel at line 128. These require review.
- `zig build architecture` passed 15 of 16. The unchanged
  [panel extern](../../editor/hosts/nvim/panel.vex#L97) violates the existing
  restriction on local Lua externs. No exemption added.
- Initializer tracking misses reassignment and indirect escapes. No ownership
  proof or value copying is implemented. VEX-004 stays open.

### 2026-12-31 — Bytecode investigation

h20 reviewed emission, h21 reviewed timing and h6 verified disassembly and
measured the [baseline](benchmarks.md#bytecode-opportunities--2026-12-31).
Added a static counter under engine/bench/vex. Tested a comparison branch
versus a returned Boolean and arithmetic copies. No production emitter
changes. Next performance experiment is direct primitive comparison
branches with differential fixtures. Alias analysis remains independently
tracked. Workers released.

### 2026-12-31 — Direct comparison branches

h22 drafted the fixture, h23 and h24 reviewed opcode and control flow,
h25 summarized measurements and h26 checked instruction counts. h6 verified
the opcodes directly, fixed unordered comparisons and integrated the emitter.
[Results](benchmarks.md#direct-comparison-branches--2026-12-31) show 12,490
fewer instructions. Vex and unit tests passed, including 28 differential
cases in each JIT mode. Workers released. Leave alias work independent.

### 2026-12-31 — solo contributor, alias joins and panel budget

- Finished the interrupted h27–h30 slice. `VarEntry` is public in `lower.zig`;
  `lower_stmt.zig` snapshots every local at an `if` join and clears provenance
  for any binding either branch reassigned. The rule is permissive: findings
  stay migration candidates, not proof. `compiler.zig` drops the invalid
  `let a = []` example that needed a type annotation.
- Constant-specialized arithmetic (`VN`/`NV`, 256 constant slots) is verified
  by [constant_arithmetic.vex](../../engine/tests/lang/vex/fixtures/behavior/constant_arithmetic.vex).
- Removed the local Lua `compact.text` extern from `hosts/nvim/panel.vex`. The
  snapshot budget is ported to Vex next to the panel, so the architecture check
  passes 16/16 with no exemption.
- Evidence: `zig build test-vex test-unit` 34/34 steps, 820 fixtures per JIT
  mode, 96 seeded, 28 differential cases per mode; `zig build architecture`
  16/16; `make -C environment/config/nvim vex check vex-test architecture`
  clean, 116 Vex tests; `vex test --differential editor/hosts/nvim` 26 passed.
  Paired cases on a mounted panel are still unrun.

### 2026-12-31 — h19, VEX-004 direct returns at 497c909

- In `lower_stmt.zig`, trace a synchronous module function's sole return
  or tail expression through field and index projections to its parameter.
  Follow only the corresponding argument. Assuming all arguments alias the
  result would flag fresh values and unrelated inputs. Skip shadowed callees.
- Added `compiler.zig` cases for nested calls, reassignment, shadowing,
  fresh results and opt-in diagnostics. Normal checking remains unchanged.
- Passed Zig formatting, `zig build test-vex test-unit architecture` and
  `zig build`. The CLI reported zero ordinary editor diagnostics and 18
  migration candidates with `--audit-aliases` (expected exit 1). A separate
  identity helper reproduction flagged the mutation at line 1, column 95.
- Released h19 ownership. Multi-statement returns, forwarding bodies,
  externs and indirect calls remain unresolved. Next step above.
  Native Lua tool changes are independent of this slice.

### 2026-12-31 — h19, user-approved design-first sequence

The user confirmed the six-stage plan. This supersedes the preceding
implementation handoff. Continuing the alias audit first would leave core
syntax and lifecycle decisions unresolved. Preserve the work for stage 4.
The roadmap records the sequence, the index points here and the agent guide
assigns review roles. Approval covers sequencing and direction. Individual
drafts still need review. Documentation only, with no compiler or runtime
changes in this handoff. Released h19 ownership. Draft 07 is next.

### 2026-12-31 — h19, Draft 07 at 497c909 plus saved reset plan

DeepSeek h20 authored the proposal. h24, h25 and h26 reviewed syntax,
lifetime and host evidence after h21–h23 encountered permission prompts.
h19 integrated the draft and index. Keep selection on the panel so row removal
cannot erase panel state. Client-owned requests can outlive one borrower.
Reject stale activations by generation because keys can be reused.
Selection clearing and handler allocation remain open. Documentation checks
cover links, anchors, fences and whitespace. Paired runtime cases remain
unrun pending implementation. Roles released. Next task is Draft 08.

### 2026-12-31 — h19, Draft 08 at 497c909 plus local drafts

DeepSeek h27 drafted modules and hosts. h28 and h29 reviewed lifetime and
host contracts. h19 integrated hosts.md and the index. Keep registration
cleanup in the task awaiting dismissal because a setup-only defer revokes
too early. Snapshot listener identities and revalidate at delivery. Capability
spelling and borrowing across suspension remain open. Documentation checks
cover links, anchors, fences and whitespace. Paired tests await implementation.
Roles released. Next task is Draft 09.

### 2026-12-31 — h19, design sequence through 10

At 497c909 plus local design work, DeepSeek h30 and h31 drafted and reviewed 09. h32 and h33 covered 10. h19 integrated both, the index and agent guide.
Measure logical cleanup before forced GC and retention separately. Distinguish
observed pauses from event-loop delays. Keep the panel adapter in fixtures.
Documentation checks cover links, anchors, fences and whitespace. Compiler,
mounted replay and measurements await implementation. Roles released.
Next task is the proposed specification, starting with syntax conflicts.

### 2026-12-31 — h19, Stage 2 candidate at 497c909 plus saved drafts

DeepSeek h34 reviewed syntax, h35 lifetimes and h36 application conflicts.
h19 integrated specification.md, index, guide and this ledger. Recommend
a Boolean cycle result so a miss leaves selection unchanged. A stale click
never invokes the command. Require bounded host captures across suspension.
These recommendations supersede conflicting examples for the next study
only. No language feature was approved or implemented here. Documentation
checks cover links, anchors, fences and whitespace. Execution remains unrun.
Roles released. Next task is the Stage 3 application study above.

### 2026-12-31 — h19, Stage 3 study and adversarial review

At 497c909 plus local drafts, h19 wrote applications.md, then h37–h40
independently reviewed the plan. h19 reconciled findings in review.md and
updated the index and guide. Reverse defers already revoke the stream first.
R1–R3 need ordering decisions before their implementation. Links, anchors,
fences and whitespace checked. No runtime or compiler coverage claimed.
Reviewers released. Next task is R1.

### 2026-12-31 — h19, R1–R3 plan refinement

Baseline 497c909 plus Stage 3 drafts. Updated applications, specification,
harness, async, reactivity and review. Prefer a private committed record over
an irreversible send in a transaction. Require release plus matching drain
acknowledgement. Bound observer feedback independently of scheduler ticks.
DeepSeek h41 and h42 reviewed the revision. Distinguish derive cycles from
observer feedback and charge attempts to a shared origin counter so failed
retries cannot escape the bound. Documentation checks cover links, anchors,
fences and whitespace. No runtime evidence yet. Released roles. Next is R8.

### 2026-12-31 — h19, second independent pre-implementation review

Baseline 497c909 plus local design drafts. Native DeepSeek h43–h47 reviewed
identity, compiler rules, authority, lifetime and verification. h19 triaged
the [findings](review.md#second-independent-review). Equal final keys cannot
identify a same-commit replacement. Decide G1 first. G2–G4 add ordering
checks and an open host-echo question. The two compiler examples are controls.
Links, anchors, fences and whitespace checked. No compiler or runtime runs.
Roles released. No implementation authorization inferred from this review.

### 2026-12-31 — h19, G1–G4 design decisions

At 497c909 plus local drafts the user requested settlement of all four gates.
Updated specification, components, applications, hosts and review. G1 supersedes
the earlier removal rule. A source-owned non-recycled ID distinguishes replacement
from an edit. Derive selection from membership to avoid a second write.
G2 serializes claim with authority checks. G3 assigns failed registration
cleanup to the adapter. G4 preserves origin through echoes and protects
committed effects. These decisions supersede open questions in earlier
reviews. Links, anchors, fences and whitespace checked. Execution remains
pending. Released h19 ownership. Next task is S2–S4 above.

### 2026-12-31 — h19, final language pass and observability plan

At 497c909 plus local drafts, consolidated D1–D5 and updated linked design
examples. Context determines optional lifting. Void omission never hides
failure. Recovery preserves the next declaration. A trusted registered
callback is bounded by the returned handle. Only fresh construction transfers
ownership in this slice. General moves and unrestricted borrowing stay deferred.

DeepSeek h48–h51 contributed phase tracing, independent oracles, failure
injection and replay controls. Integrated observability.md, testing, index
and agent guide. Require evidence before expanding each implementation slice.
Checked documentation links, anchors, fences, sample JSON and whitespace.
No compiler, CI, benchmark or runtime execution in this design pass.
Released roles. Next is O1–O2 and D3.

## Updating this ledger

The coordinator updates this ledger. Workers send the coordinator their
handoff records. A solo contributor owns both responsibilities.

1. Read this file and inspect live buffers and local changes before editing.
   Record the active task and session when starting work that another agent
   could duplicate. Leave unrelated edits intact.
2. Keep proposals in linked drafts, current behavior in [language.md](language.md)
   and [grammar.md](grammar.md), reproducible defects in [issues.md](issues.md)
   and measurements in [benchmarks.md](benchmarks.md).
3. Append a dated entry with session, decision and rationale, alternatives,
   changed paths, evidence, checks run and remaining risks. Mark a reversal
   as superseding an earlier entry. Preserve the original reasoning.
4. Distinguish proposed, accepted, implemented and verified work. Record
   explicit acceptance separately from implementation. Cite tests, commands
   and failing seeds where applicable. Record skipped checks and why.
5. Before handoff or interruption, refresh the table and **Resume here**
   with one concrete next action, dependencies and blockers. Link new drafts
   from this file. Never rely on access to a chat transcript.
