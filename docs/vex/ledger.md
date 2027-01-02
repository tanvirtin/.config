# Vex redesign ledger

## Resume here

**Next work is the component and class reset.** Claim the active row. Compare
one existing editor view and its store with [components](components.md) and
the [roadmap](roadmap.md). Record the host dependencies, ownership and teardown
order in a representative fixture before changing the grammar. Plan a single
replacement for each existing construct. Keep the editor operational.

Use `function` for declarations, closures and function types. The compiler rejects `fn`. The block migration is complete at `79bf1fc4`. Keep the rejection tests for
legacy braces. Earlier next steps below are historical.

## Earlier handoffs

**2027-01-01 — hard cutover complete: legacy brace blocks rejected.** h11
removed the legacy brace parser branches: `parseBracedBlock`,
`parseLegacySvgGroup`/`parseLegacySvgIf`, brace body paths in function/test/
view/extern/store/match/if/while/for/closure/catch, and the `legacy_brace` token
role plus `vex inventory`. Former brace blocks now fail with the diagnostic
`brace blocks are removed; use 'end' syntax` at the opening brace. Migrated
embedded Vex in test harnesses (`differential.lua`, `boot.lua`,
`hardening.zig`, `compiler.zig`, `compiler_twins_test.zig`,
`checker_trace_test.zig`, `parser*.zig`, `generate.zig`, `conformance.zig`,
`duplicate.vex.in`, `fault.vex.in`); generator now emits `if ... then ... else
... end`; fixed `checker.declSignature`/store labels for multi-line headers.
Converted brace-migration tests into cutover rejection tests. Verified from
`engine` on a fresh cache: `zig build -j2 --cache-dir "$(mktemp -d)" test-unit
test-vex architecture --summary all` 37/37 steps and 465/465 tests passed,
differential 30/30 JIT on/off, fixtures 840/96 both modes. From root: `vex
check --root editor` clean, `vex fmt --check --root editor` clean, `vex test
--root editor` 116/116, bundle built, `git diff --check` clean. Do not mark the
full redesign done: component/class reset and remaining migration backlog stay.

**2027-01-01 — all .vex legacy braces migrated; script removed.** h11 migrated
every `.vex` file in the repository to end-only syntax: editor 3350 to 0,
fixtures 202 to 0, plus `engine/bench/vex/workload.vex` and
`engine/tests/lang/vex/rattle.vex`. Added canonical `do ... end` block
expression parsing and formatter support; fixed formatter `markSpan` duplicate
open/close tracking and canonical if-expression spans; made SVG `on:*`
attributes parse canonical `{expr}`/`{do ... end}` handlers instead of legacy
braced blocks and migrated the two statement handlers plus the differential
input handler; updated five compile-error fixture line/column annotations.
Removed `engine/tools/migrate_legacy_braces.py` per direction once inventory
reached zero. Added compiler and formatter coverage for `do` blocks and inline
if expressions. Verified fresh-cache `zig build -j2 --cache-dir "$(mktemp -d)"
test-unit test-vex architecture --summary all`: 37/37 steps and 465/465 tests
passed, differential 30/30 both JIT modes, fixtures 840/96 both JIT modes;
editor `vex check --root editor` clean, `vex test --root editor` 116/116,
bundle built, `vex fmt --check --root editor` and fixtures clean; targeted
vusted 101/101 including syntax/markdown/winbar/PlanPanel/status_line; `git
diff --check .` clean. Live Neovim stale LSP and bundle were restarted/reloaded
and messages cleared; only the expected compile-error fixture diagnostic
remains. Next hard cutover: migrate remaining embedded test sources (notably
differential.lua), remove legacy brace parser branches and positive brace
fixtures, and make former block forms reject with diagnostics. Do not mark the
full redesign done.

**2027-01-01 — migration automation validated on subset; row released.** h11
added `engine/tools/migrate_legacy_braces.py` and extended `vex inventory
--json` with paired closing-brace `end_line`/`end_col`. The script converts
supported legacy brace blocks to end-only syntax preserving source trivia,
then `vex fmt` canonicalizes: declarations (fn/async fn/closure fn/struct/enum/
view/extern/store/test/timer/invariant), if/else branches, if expressions,
if-let, for/while including SVG legacy groups, and defer on_cancel; it removes
comma field separators in struct/enum declaration blocks and fails loudly on
unsupported match/catch/else-if/bare-block/handler forms. Migrated a 13-file
editor subset covering those constructs: `editor/agent_ui/picker/tabs.vex`,
`editor/std/time.vex`, `editor/hosts/nvim/diagnostics.vex`,
`editor/ui/breath.vex`, `editor/agent_ui/transcript/help_table.vex`,
`editor/hosts/nvim/options.vex`, `editor/ui/tone.vex`,
`editor/surfaces/canvas.vex`, `editor/ui/design/static.vex`,
`editor/core/utils/math.vex`, `editor/ui/design/motion.vex`,
`editor/hosts/nvim/ui.vex`, `editor/std/host.vex`; zero inventory marks remain
in them (editor total 3390 to 3350 blocks, 90/90 files) and rerunning `--check`
produces no diff. Verified: 13 migrated files pass `vex fmt`; `vex check --root
editor` passed; `vex test --root editor` 116/116; `make -C
environment/config/nvim vex` bundle built; fresh-cache `zig build -j2 --cache-dir
"$(mktemp -d)" test-unit test-vex architecture --summary all` 37/37 steps and
463/463 tests passed, differential 30/30 both JIT modes; `vex fmt --check --root
editor` remaining drift files 18 to 17 (`canvas.vex` now clean); `git diff
--check .` clean. Unsupported match/catch/else-if/bare-block/handler forms
remain; remaining 3350 editor blocks and 202 fixture blocks need batch
migration and later legacy parser removal. Hard cutover pending. Do not mark
the full redesign done.

**2027-01-01 — parser-marked legacy brace inventory established.** h11 added
the `legacy_brace` token role, marked open and close tokens on every legacy
brace-block parser path (blocks/functions, struct/enum/view/extern/store
declarations, match braces, invariant braces, SVG legacy control groups/match
arms and attribute handler blocks), and added `vex inventory [--json] (--root
dir | files...)` emitting opening braces as sorted `path:line:col` or JSON.
Import, map/struct literal and interpolation braces stay plain. Added
`compiler_twins_test.zig` coverage for marked block braces and unmarked literal
braces. Baseline inventory: `vex inventory --root editor` 3390 blocks across
90/90 files; `vex inventory --root engine/tests/lang/vex/fixtures` 202 blocks
across 32/41 files; repeated runs identical and JSON parsed 202 entries.
Verified from `engine`: `zig fmt --check` on changed files, fresh-cache `zig
build -j2 --cache-dir "$(mktemp -d)" test-unit test-vex architecture --summary
all` 37/37 steps and 463/463 tests passed, differential 30/30 on JIT off and
on. From the repository root: `vex check --root editor` passed, `vex test --root
editor` 116/116, targeted vusted 52/52, `git diff --check .` clean. Earlier
parseBracedBlock-only counters (about 2542 editor / 145 fixture blocks) were
incomplete because they excluded other legacy brace-block sites. Next validate
migration automation on a subset; hard cutover remains pending. Do not mark the
full redesign done.

**2027-01-01 — SVG text/control ambiguity resolved; row released.** h11
implemented the documented raw-text rule for `<text>` and `<tspan>`: bare
line-initial `end`/`else` and control-like prose stay literal text, while
`{expr}` interpolation (including fragments `{<>if ... then <tspan>...</tspan>
end</>}`) and record/struct braces stay intact. Migrated editor `<text>`
controls in `status_line.vex`, `plan_panel.vex`, `winbar.vex` and
`ask_card.vex`, and the JSX text-control differential case, to fragment
interpolation with end-syntax controls. Added `compiler_twins_test.zig` literal
prose/record-brace coverage and the differential
`svg_text_literal_control_prose_and_record_braces` render case. h11 verified
from `engine`: `zig fmt --check
src/lang/vex/{parser_svg,compiler_twins_test}.zig`, `zig build -j2
--cache-dir "$(mktemp -d)" test-unit test-vex architecture --summary all`
37/37 steps and 462/462 tests passed, differential 30/30 on JIT off and on,
`git diff --check .` clean. From the repository root: `vex check --root
editor` passed, `vex test --root editor` 116/116 (51 pure, 65 host), and
targeted vusted `winbar_spec.lua`, `PlanPanel_spec.lua` and
`status_line_spec.lua` specs 52/52. `vex fmt --check --root editor` still
reports pre-existing legacy-brace indentation drift in 18 files (including
legacy braces in three touched files); `status_line.vex` is now clean. Standalone fmt 47/47. Legacy migration remains
mandatory; next establish a reproducible parser-marked inventory and validate
migration automation on a subset. Hard cutover is pending. Do not mark the
full redesign done.

**2027-01-01 — views/extern/SVG end round verified; all rows released.** h4
implemented real view/statusline/popup/panel timer extern end and fixed the
`store` event dot postfix. h5 added SVG `end` for `if`/`for`/`match` with case
and group `do`. h9 updated formatter AST and tests. h6 extended
`compiler_twins_test.zig` and explicit formatter discovery in `compiler.zig`.
h7 added `end_views.vex` and the `differential.lua` `svg_end_child_controls`
case with independent render outputs. h8 verified from `engine` with a fresh
cache: `zig fmt --check
src/lang/vex/{parser,parser_svg,parser_store,compiler,fmt,compiler_twins_test}.zig`,
`zig build -j2 --cache-dir "$(mktemp -d)" test-unit test-vex architecture
--summary all` 37/37 steps and 461/461 tests, `git diff --check .` clean,
standalone fmt 47/47 overlapping and differential 29/29 with JIT off and on.
This is not a redesigned component model. Legacy migration remains mandatory:
the temporary `parseBracedBlock` counter estimated about 2542 editor blocks
across 78/90 files (374 offsets unreliable) and about 145 fixtures across
31/40 files; it excludes other parser sites and is not exhaustive. Baseline
`1729a27` plus dirty working tree. This ledger session ran no builds. Next
establish a reproducible parser-marked inventory, validate migration automation
on a subset, and resolve SVG text/control ambiguity including line-initial
`end`/`else` and control prose; preserve interpolation and record braces. Hard
cutover is pending. Do not mark the full redesign done.

**2027-01-01 — defer audit and store end migration verified; all rows
released.** h3 deferred dynamic callback contextual `.idle` and captured the
struct callee once. h6 added non-call assignment rejection. h7 added
`defer_callbacks.vex` covering bare shorthand and mutation of the original
callback, verified on both backends with JIT off and on. h5 migrated the
cancellation search in `differential` (`cleaned==1`). h4 added `store` end in
`parser_store.zig` with `fn`/`action` async derive `on` invariant and recovery;
h9 updated the formatter and h10 added `end_store.vex` with negative
diagnostics. h7 fixture `[1,2,2,3]` passed on both backends with JIT in both
modes; this is not runtime mount/unmount verification. h8 verified from
`engine`: `zig fmt --check
src/lang/vex/{lower_defer,parser,parser_store,fmt,compiler_twins_test}.zig`,
`zig build -j2 --cache-dir "$(mktemp -d)" test-unit test-vex architecture
--summary all` fresh 37/37 steps and 440/440 tests, and `git diff --check .`
clean. No claim that all dynamic call forms are solved. Legacy braces remain
migration input only. Baseline `1729a27` plus dirty working tree. This ledger
session ran no builds. Next audit components/views/extern and SVG; keep
runtime mount/unmount verification in the backlog and keep the hard cutover
criterion. Do not mark the full redesign done.

**Stage 4.1 in-process evidence passed.** [Work packages](implementation.md)
track the remaining [observability plan](observability.md).

**Stage 4.2 — isolated D3 driver passed focused tests.** `parser_gate.zig`
turns the isolated tree into a missing-end diagnostic with opener, nested and
fix spans, propagates a closed report sink and publishes only a clean tree to
a spy. Production emitter, filesystem overwrite and the shipping parser remain
out of scope and unverified.

**Stage 4.3 — package 3 partial only.** `checker_observation.zig` is an
isolated semantic model, not a source checker. h6 supplied the model, h5, h7
and h8 the tests, and h2 registered and verified them: an independent guarded
subset oracle, D1 bindings, D2 call returns and a small enum coverage mask.
No actual source, traces, production checker, fallback evaluation or closure
verification. A contextual unknown input requires review.

**Closure and declaration end — partial.** Released the closure/declaration
row. h26 added anonymous block `fn ... end` in the shared parser with a
missing-closure-body diagnostic/recovery at the caller delimiter. h27 added
`struct ... end` and `enum ... end` in `parser_declarations.zig`. h29 updated
`fmt.zig` AST tests, h30 added `fixtures/behavior/end_declarations.vex`, and
h31 added `compiler_twins_test.zig` cases; h28/h12 reviewed and h14 checked.
A bare enum variant `end` conflicts with the terminator while `end: Number`
fields are fine; recovery at a following `fn` treats it as top-level, with
ambiguity audit deferred. h14 ran from `engine`: `zig fmt --check` on `parser,
parser_expr, parser_declarations, compiler_twins_test, fmt` under
`src/lang/vex/`, `zig build --cache-dir "$(mktemp -d)" test-unit test-vex
architecture --summary all` 37/37 steps and 428/428 fresh, and `git diff
--check .` clean; both backend artifacts executed both JIT modes and two
format passes were identical. No permanent dual syntax; single-syntax cutover
and legacy-brace removal criterion remain. Next was `test`/`defer`/`catch`
end (below), then `store`/`action`/`derive`, component/extern and SVG; literal
and import braces stay distinct. SVG parity and enum binding-path audit remain
parked backlog. Do not mark the full redesign done.

**`test`/`defer`/`catch` end — verified.** Released the `test/defer/catch`
row. h27 added `test "name" ... end` and ordinary `defer call()` in
`parser.zig`; `defer` accepts a call expression only, not `defer do ... end`.
h26 added local `catch err do ... end` in `parser_expr.zig`, distinct from
`try` propagation. `on_cancel do ... end` remains distinct and is not a defer
alias. h29 updated `fmt.zig`, h30 added `fixtures/behavior/end_cleanup.vex`
and h31 added `compiler_twins_test.zig` cases; h28 and h12 reviewed. Legacy
braces remain temporary migration input only. h2 verified from `engine` with
a fresh cache: `zig build --cache-dir "$(mktemp -d)" test-unit test-vex
architecture --summary all` 37/37 steps and 433/433 tests, plus a fresh
`vex test end_cleanup.vex` 2/2. Actual cancellation is untested and a closure
callee fallibility gap remains. Defer registration is verified below. Next is
auditing those gaps before `store`/`action`/`derive`, component and extern,
and SVG. Literal and import braces stay distinct. SVG parity and enum
binding-path audit remain parked backlog. Do not mark the full redesign done.

**Defer registration — verified.** Released the defer registration row. h3
lowered ordinary `defer call()` once at registration in `lower.zig`,
`lower_stmt.zig` and `lower_defer.zig`, capturing callee, receiver and
arguments so later mutation, closure or receiver rebind cannot change the
registered call. h4 added `fixtures/behavior/defer_registration.vex` and
`fixtures/behavior/defer_targets.vex` covering mutable scalars, side-effecting
arguments, closure and receiver rebind, shadowed builtin-named closures,
typed empty list arguments and break/continue/early-return cleanup. Both
backends were red before the lowering change and green after. h2 verified
from `engine`: `zig build -j2 test-unit test-vex architecture --summary all`
37/37 steps and 138/138 tests; `zig fmt --check
src/lang/vex/lower{,_defer,_stmt}.zig`; `git diff --check .` clean. Known
risks: partial expected-type hints for methods and dynamic callees, legacy
`defer` non-call fallback, and cancellation is not verified. Next audit
those gaps before the `store`/`action`/`derive` end migration. Do not mark
the full redesign done.

**Decision — one syntax per construct.** Final Vex has one syntax per construct.
End-only blocks are a hard cutover criterion; legacy braces are temporary
migration input only, with no permanent switch. Migrate the editor and tests,
then remove legacy parser branches and positive brace fixtures. Former block
forms must reject with diagnostics, the canonical formatter emits end-only
syntax, and record literals and other brace forms stay distinct. Do not mark
the full redesign done.

**Parked implementation backlog.** Preserve the opt-in [VEX-004 audit](issues.md#vex-004--mutable-local-can-change-immutable-parameter),
direct branches and arithmetic optimizations. Revisit cycle-safe forwarding
summaries, externs and indirect escapes during implementation. Keep audit
findings distinct from ownership guarantees. Defer compiler edits, optimization
experiments and application ports until their [roadmap stages](roadmap.md#pre-m6-language-reset).

## Active work

Use the [agent guide](agent-guide.md) for assignments, dependencies,
verification and optimization loops. The next task above is available until
claimed. A proposed split in the guide does not assign work.

No active rows.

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

### 2026-12-31 — h19 to h1, 4.1 evidence

Design baseline 1729a27 plus existing alias work. Split parser_driver.zig and
parser_evidence.zig to respect architecture boundaries. compileObserved passes
a bounded optional trace through lexer and parser. Unit fixtures check repeat
runs, overflow, corruption, diagnostic parity and both emitted outputs.
Zig format and zig build test-vex test-unit architecture passed 37/37 steps
and 43/43 reported tests. No CLI tracing or persistent replay yet.
Released h19 assignment. D3 fixture next.

### 2026-12-31 — h1 and DeepSeek h2, D3 isolated test scanner

- At 1729a27 plus the 4.1 working tree, h2 proposed `parser_blocks.zig`, the
  isolated recovery parser: token-driven, bounded stack, tag and language
  frames, contextual `end`, first-diagnostic offsets and error count. h1
  integrated it and registered the module in `compiler.zig`. No shipping
  parse path is routed through the scanner, so it checks the fixture without
  altering the shipping parser.
- The `<Rule>` in the fixture's signature is a generic type argument, not a
  component name. Reading it as a UI regression treats a generic type
  argument as a plain component.
- h2 reported exit 0 for
  `zig build test-vex test-unit architecture --summary all`: 37/37 steps,
  `architecture` 16/16 rules, `test-unit` cached. Rechecked local runs:
  `zig build test-vex --summary all` 23/23 steps. Not re-run and not claimed
  here: shipping CLI tracing, replay, bundle emission, mounted panel parity.
- Remaining risk: the scanner is a parallel path, not the parser. Next task
  above is production-independent parser integration; the shipping parser
  stays operational until that is proven. Released h1 and h2; D3 row removed.

### 2026-12-31 — h1 and DeepSeek h2, D3 fixture

At 1729a27 plus the 4.1 working tree, h2 supplied the isolated fixture.
h1 integrated independent valid and invalid literals, corrected the insertion
offset and registered the tests in compiler.zig. Updated implementation.md
to match parser_evidence.zig and parser_driver.zig. Zig formatting and
zig build test-vex test-unit architecture passed 37/37 steps and 46/46
reported tests. This checks byte spans and repair, not parser behavior.
Released roles. Next is isolated D3 parsing.

### 2026-12-31 — h1, isolated structural recovery

DeepSeek h2 implemented parser_blocks.zig, h4 extended parser_recovery_test.zig
and h5 reviewed boundary cases. h1 rejected double pops, header rescans and
an off-by-one depth check. The test-only path now bounds headers at 256
tokens and accepts depth 64 while rejecting 65. It checks the closing tag,
loop and match locations, insertion offset and trailing function name.
Focused Zig run passed 13/13. Zig fmt and zig build test-unit test-vex
architecture --summary all passed 37/37 steps and 57/57 reported tests.
No production parser, AST or emitter conformance is claimed. Roles released.

### 2026-12-31 — h1, D3 structural tree

DeepSeek h2 integrated tree construction into parser_blocks.zig. h4 hit
the repeated diagnostics guard. h5 supplied independent tree tests for
parser_recovery_test.zig. h1 rejected duplicate tag pops, incorrect node
recovery and false missing-end repairs. Kept comparisons distinct from tags.
Focused zig test passed 18/18. After correcting the unmanaged container,
zig build test-unit test-vex architecture --summary all passed 37/37 steps,
62/62 reported tests. Formatting passed. Released roles. Driver gate next.

### 2026-12-31 — h1, isolated parser_gate

h1 coordinated h2 on parser_gate.zig, h5 on parser_gate_test.zig and h3 on
this ledger. The isolated entry turns the recovered tree into the D3
missing-end diagnostic: a closing-tag span, opener and nested related spans,
and a zero-width insertion fix before the tag. Each recovery step consumes
input or pops a frame; EOF reports its remaining openers, lexical input
reports a zero offset, and allocation faults surface rather than partial
diagnostics. A closed report sink propagates its error and never falls back
to publication. Only a clean tree reaches the spy publisher, so a sentinel
artifact survives a recovered tree. This is a test-only boundary with no
production emitter and no filesystem overwrite guarantee.

Verified by `zig fmt --check src/lang/vex/parser_gate*.zig`, a focused `zig test`
of parser_gate_test.zig against the foundation module, 23/23, and
`zig build test-unit test-vex architecture --summary all` 37/37 steps and
67/67 tests; `git diff --check` is clean. No commits. Roles released; the D3
driver row removed.

### 2026-12-31 — h1, package 3 partial observation model

Partial delivery only. h6 wrote `checker_observation.zig`: an isolated
semantic model covering D1 bindings, D2 call returns and a small enum
coverage mask. h5, h7 and h8 supplied `checker_observation_test.zig` with an
independent guarded-subset oracle. h2 registered the tests in `compiler.zig`
and ran the checks. The model consumes described inputs rather than source
files, so it is not the production checker: no actual source, traces,
fallback evaluation or closure verification is claimed, and a contextual
unknown input requires review.

Verified from `engine`: `zig fmt --check src/lang/vex/checker_observation*.zig`,
`zig test src/lang/vex/checker_observation_test.zig` 8/8, and `zig build
test-unit test-vex architecture --summary all` 37/37 steps and 75/75 tests.
The package stays partial. Next above is P3: connect actual checker
observations with source spans and independent twins, then trace parity and
corruption tests. Released h1, h6 and h2; P3 row removed.

### 2027-01-01 — h1, P3 source checker trace partial

Partial delivery only. h6 added `analyzeTraced` in `checker.zig` and the
opt-in caller-bounded `checker_trace.zig`: RHS events carry expected and
actual types with source spans, and the formatter moved to `types.zig` after
the 1440-line limit rejection. The checker observes the first binding only;
lowering still diagnoses a binding type mismatch separately, so no end-to-end
type trace parity is claimed. h8 added `checker_trace_test.zig` source twins,
matched-hit parity, corrupt, missing and overflow rejection, and formatter
review. h9 updated `compiler.zig` so a real compile accept and reject report
the binding mismatch span plus the exact `checker_trace.zig` ring 2
classification, with the engine architecture/rules.zig limit retained. h2
verified from `engine`: `zig fmt --check` on the six files, `zig build test-unit
test-vex architecture --summary all` 37/37 steps and 78/78 tests, and
`git diff --check .` clean. Next above is the paired binding second slot
observation with a hand-labelled regression, then the remaining D1/D2 twins
and pattern coverage. Released h1, h6 and h2; P3 row removed.

### 2027-01-01 — h1, P3 paired binding observation

Partial delivery only. h6 made `checkCall` a direct check in `checker.zig`
and `checker_trace.zig`, observing both slots in a single pass: both events
share the RHS span, expected types come per annotation, and the second actual
is `ty_invalid` with an explicit `second_result` of `.error_optional` for
`T,Error?`, `.absent` for a single or `Error?`-only form and `.unknown` when
unresolved. h8 verified the four shapes, hit parity, corruption and overflow
in `checker_trace_test.zig`. h9 reviewed the semantics and spans. h2 verified
from `engine`: `zig test --dep foundation -Mroot=src/lang/vex/checker_trace_test.zig
-Mfoundation=src/foundation/root.zig` 5/5, `zig fmt --check` on the three
files, and `zig build test-unit test-vex architecture --summary all` 37/37
steps and 80/80 tests. The checker observes the signature only; lowering still
validates pairs and narrows. Next above is the actual D1 optional source twins
with their trace and lowering diagnostic, then remaining D2 pattern coverage.
Released h1, h6 and h2; P3 row removed.

### 2027-01-01 — h1, P3 D1/D2 source twins partial

Partial delivery only. h11 added optional source-twin evidence in
`checker_trace_test.zig` including false and none cases, hit parity and
corruption rejection. h9 added `compiler_twins_test.zig` and registered it in
`compiler.zig` for typed none versus untyped, `Text?` lift versus incompatible
and paired fallible versus bare value plus error. Rejections assert exact
diagnostics and spans; acceptance checks compilation only. h12 reviewed the
twins and h14 verified from `engine`: focused `checker_trace_test.zig` 6/6,
`zig fmt --check src/lang/vex/compiler.zig src/lang/vex/compiler_twins_test.zig
src/lang/vex/checker_trace_test.zig`, `zig build test-unit test-vex architecture
--summary all` 37/37 steps and 84/84 tests, and `git diff --check .` clean. No
production changes. D1/D2 remain partial: some constructors are unsupported,
so no nested rejection is claimed, and runtime lift is untested. Next isolate a
suspected bare `Error?`-only call acceptance with a handled twin before
changing semantics, then add pattern coverage. Released h1; P3 row removed.

### 2027-01-01 — h1, P3 tail bypass fix and pattern twins

h16 and h17 fixed the production discarded block-tail bypass through shared
`lowerDiscardedExpr` for known fallible calls including void function and
async, store actions and control-flow tails, preserving returned values. h15
added `compiler_twins_test.zig` cases for error-only and pair calls, nested
`if`, and the diagnostic suggestion of `const err` versus `const v` and `err`.
h11 and h15 added current `Bool` optional enum wildcard source-exhaustiveness
positive and missing twins. h12 reviewed the change.

h14 verified from `engine`: `zig fmt --check
src/lang/vex/{lower,lower_stmt,lower_async,lower_store,compiler_twins_test}.zig`,
`zig build test-unit test-vex architecture --summary all` 37/37 steps and
90/90 tests, and `git diff --check .` clean. A fresh CLI using a temporary
prefix accepted the bound error and rejected both bare calls in text and JSON
at 2:10. No installed binary was updated. Next verify duplicate and unreachable
arms, pending redesigned guards and alternatives. No complete pattern support
is claimed. Released h1 and all roles; P3 row removed.

### 2027-01-01 — h1, P3 duplicate/unreachable match round 1

Round 1 completed duplicate and unreachable arm checks after exhaustiveness,
preserving wildcard and enum messages, using hash-set membership and count,
and extracted `lower_match.zig`. Verified from `engine`: `zig build test-unit
test-vex architecture --summary all` 37/37 steps and 95/95 tests; formatting
and `git diff --check .` are clean. Next implements guards and alternatives:
h18 parser/lexer/ast/token, h17 `lower_match`, h19 IR and both backends, h15
`compiler_twins_test.zig`, h20 differential tests, h12 review, h14 builds and
h1 coordinator. No complete pattern support is claimed.

### 2027-01-01 — h1, P3 ordinary brace match guards and alternatives

Round 2 implements ordinary brace match `|` alternatives with shared names,
types and field paths. An `if` `Bool` guard is scoped after the binds and
before the body, false continues to later arms and the guard provides no
guaranteed coverage. h18 covered lexer, parser, AST and checker; h17
`lower_match` sparse-hash coverage with balanced `OR`; h19 IR walks, verifier,
Lua `nvim_match.zig` and LJBC; h15 `compiler_twins_test.zig`; h20
`fixtures/behavior/match_guards_alternatives.vex` side-effect order; h12
reviewed and h14 verified.

From `engine`: `zig fmt --check` on `ast, token, lexer, parser_expr, checker,
ir, ir_walk, ir_verify, lower_expr, lower_match, compiler_twins_test,
backend/ljbc_expr, backend/nvim, backend/nvim_match` under `src/lang/vex/`
(14 files clean), `zig build test-unit test-vex architecture --summary all`
37/37 steps and 103/103 tests, and `git diff --check .` clean. Both backend
fixture artifacts ran with JIT off and on. Current limitations are ordinary
expressions only and no SVG or record pattern/end syntax. Next audit SVG
parity and binding paths across different enum field names; do not mark the
full redesign done. Released all roles; P3 row removed.

### 2027-01-01 — h1, single-syntax cutover decision

User decision: final Vex has one syntax per construct. End-only blocks are a
hard cutover criterion, not a style preference. Legacy brace blocks are
temporary migration input only, with no permanent switch or dual syntax.
Migrate the editor and tests to end-only syntax, then remove legacy parser
branches and positive brace fixtures. Former block forms must be rejected with
diagnostics, the canonical formatter emits end-only syntax, and record/struct
literals and other brace forms stay distinct from blocks. Recorded the
criterion in [roadmap](roadmap.md#architecture-constraints). Documentation
decision only; migration and rejection checks remain unrun. Do not mark the
full redesign done.

### 2027-01-01 — h1, end-only named function and match case/end

Partial delivery only. h21 added named function `end` syntax in `parser.zig`
and `parser_block_syntax.zig`. h22 added contextual `case/end` guards and
alternatives in `parser_expr.zig`. h23 added `compiler_twins_test.zig` cases
with exact missing-end and `case` spans plus entirely brace-free
`fixtures/behavior/end_blocks.vex`. h24 updated `fmt.zig` with AST-based
indent. h12 reviewed and h14 verified from `engine`: `zig fmt --check
src/lang/vex/{parser,parser_expr,parser_block_syntax,compiler_twins_test,fmt}.zig`,
`zig build test-unit test-vex architecture --summary all` 37/37 steps and
115/115 tests, and `git diff --check .` clean. Fresh CLI fixture outputs were
`[11,11,1,3,0]` via LJBC and nvim with JIT off and on; formatting twice is
byte-identical. Legacy brace forms remain temporary migration input only under
the hard removal criterion. Next implement `if ... then ... else ... end` and
`while`/`for ... do ... end`, then remaining blocks and migration. The SVG
parity and enum binding-path audit remains parked backlog. Do not mark the full
redesign done. Released all roles; row removed.

### 2027-01-01 — h1, end-only control flow

h21 and h22 implemented canonical `if ... then ... elseif ... else ... end`,
`while ... do ... end` and `for ... in ... do ... end` in `parser.zig`,
`parser_block_syntax.zig` and `parser_expr.zig`. h24 updated `fmt.zig` AST
indentation, and h12 review fixed a bare return before `elseif`. h23 added
`end_control_flow.vex` runtime coverage; h15 added `compiler_twins_test.zig`
cases with exact missing-`then`/`do`/`end` and `if` value diagnostics.

h14 verified from `engine`: `zig fmt --check
src/lang/vex/{parser,parser_expr,parser_block_syntax,compiler_twins_test,fmt}.zig`,
`zig build test-unit test-vex architecture --summary all` 37/37 steps and
125/125 tests, and `git diff --check .` clean. Fresh CLI ran both backends with
JIT off and on, two format passes were identical, and malformed headers
produced canonical diagnostics. Single-syntax cutover and legacy-brace removal
criterion remain in force; brace blocks stay temporary migration input only.
Next audit remaining block forms including closures and declarations and plan
the next end-only slice before removal. SVG parity and enum binding-path audit
remain parked backlog. Released all roles; row removed.

### 2027-01-01 — h1, end-only closures and declarations

h26 added anonymous block `fn ... end` in the shared parser and a
missing-closure-body diagnostic with recovery at the caller delimiter. h27
added `struct ... end` and `enum ... end` in `parser_declarations.zig`. h29
updated `fmt.zig` AST tests; h30 added `fixtures/behavior/end_declarations.vex`;
h31 added `compiler_twins_test.zig` cases. h28 and h12 reviewed; h14 ran the
checks.

From `engine`: `zig fmt --check
src/lang/vex/{parser,parser_expr,parser_declarations,compiler_twins_test,fmt}.zig`,
`zig build --cache-dir "$(mktemp -d)" test-unit test-vex architecture
--summary all` 37/37 steps and 428/428 tests on a fresh cache, and `git diff
--check .` clean. Both backend artifacts executed both JIT modes; formatting
twice was byte-identical. A bare enum variant `end` conflicts with the
terminator while `end: Number` fields are fine; recovery at a following `fn`
treats it as top-level, and ambiguity remains to audit later. No permanent
dual syntax: single-syntax cutover and legacy-brace removal criterion remain.
Next `test`/`defer`/`catch` end, then `store`/`action`/`derive`, component and
extern, and SVG; literal and import braces remain distinct. SVG parity and enum
binding-path audit remain parked backlog. Released all roles; row removed.

### 2027-01-01 — h1, canonical spelling acceptance gate

User decision: final Vex has one canonical spelling per construct; avoid
parallel shorthands unless they have distinct semantics. Label legacy parser
paths migration-only and pair each with a deletion test. Ordinary `defer`
accepts `call()` only; `on_cancel` is distinct and not a defer alias. Keep
`try` propagation and local `catch` distinct. Document the registration-time
argument evaluation gap for targeted verification. Added the acceptance gate
to the [agent guide](agent-guide.md#acceptance-gate-one-canonical-spelling).
Active `test/defer/catch` row remains claimed; no ownership released.

### 2027-01-01 — h1, end-only test/defer/catch

h27 added `test "name" ... end` and ordinary `defer call()` in `parser.zig`;
`defer` accepts a call expression only, not `defer do ... end`. h26 added
local `catch err do ... end` in `parser_expr.zig`, kept distinct from `try`
propagation; `on_cancel do ... end` remains distinct and is not a defer alias.
h29 updated `fmt.zig`, h30 added `fixtures/behavior/end_cleanup.vex` and h31
added `compiler_twins_test.zig` cases; h28 and h12 reviewed. Legacy braces
remain temporary migration input only under the single-syntax cutover
criterion; literal and import braces stay distinct.

h2 verified from `engine` on a fresh cache: `zig build --cache-dir "$(mktemp
-d)" test-unit test-vex architecture --summary all` passed 37/37 steps and
433/433 tests, and a fresh `vex test end_cleanup.vex` passed 2/2. Actual
cancellation is untested, and closure callee fallibility remains a known gap.
Released all roles and removed the row. Claimed the defer registration row:
h3 lowers in `lower.zig`, `lower_stmt.zig` and `lower_defer.zig` if needed;
h4 adds `fixtures/behavior/defer_registration.vex`; h2 verifies; h1
coordinates; h5 records in this ledger. Do not mark the full redesign done.

### 2027-01-01 — h1, defer registration verified

h3 lowered ordinary `defer call()` once at registration in `lower.zig`,
`lower_stmt.zig` and `lower_defer.zig`, capturing ordinary callees, receivers
and arguments at registration so later mutation, side effects, closure rebind,
receiver rebind and loop exits do not re-evaluate them. h4 added
`fixtures/behavior/defer_registration.vex` and
`fixtures/behavior/defer_targets.vex` with mutable scalars, side-effecting
arguments, closure and receiver rebind, shadowed builtin-named closures, typed
empty list arguments and break/continue/early-return cases. Both backends were
red first and green after the lowering change. h2 verified from `engine`:
`zig build -j2 test-unit test-vex architecture --summary all` 37/37 steps and
138/138 tests; `zig fmt --check src/lang/vex/lower{,_defer,_stmt}.zig`; `git
diff --check .` clean. Known risks remain partial expected-type hints for
methods and dynamic callees, legacy `defer` non-call fallback, and unverified
cancellation. Next audit those gaps before the `store`/`action`/`derive` end
migration. Released defer registration row. Do not mark the full redesign
done.

### 2027-01-01 — h11, SVG text/control ambiguity resolved

- **Decision.** Text tags (`<text>`, `<tspan>`) are raw text mode per
  [grammar](grammar.md) §§7–8: line-initial `end`/`else` and prose that looks
  like control (`if`, `for`, `match`) are literal text. `{expr}` interpolation
  (including fragments and record/struct literal braces) and nested tags stay.
  Controls inside text use interpolation expressions/fragments such as
  `{<>if cond then <tspan>...</tspan> else ... end</>}`. Container tags keep
  control flow: end syntax canonical, legacy braces migration input only.
- **Rationale and alternatives.** Line-based keyword heuristics cannot separate
  prose from controls without a delimiter. Removing all text-mode control
  parsing restores the documented zero-keyword-collision rule and one canonical
  spelling. Rejected retaining line-initial end-syntax text controls because
  prose collisions remain ambiguous.
- **Changed paths.** `engine/src/lang/vex/parser_svg.zig` (text mode simplified;
  container-only controls; removed stop-word, prose and brace text-control
  helpers), `engine/src/lang/vex/compiler_twins_test.zig` (literal control prose
  and record-brace compile test), `engine/tests/lang/vex/differential.lua`
  (migrated JSX text-controls case, added literal prose/record-brace render
  case), `editor/agent_ui/transcript/{status_line,plan_panel,winbar,ask_card}.vex`
  (migrated `<text>` controls to interpolation fragments),
  `docs/vex/{grammar,language,ledger}.md`.
- **Evidence and checks.** From `engine`: `zig fmt --check
src/lang/vex/{parser_svg,compiler_twins_test}.zig` clean; fresh-cache
  `zig build -j2 --cache-dir "$(mktemp -d)" test-unit test-vex architecture
--summary all` 37/37 steps and 462/462 tests passed, Vex differential 30/30
  with JIT off and on, `git diff --check .` clean. From repository root:
  `vex check --root editor` passed, `vex test --root editor` 116/116, targeted
  vusted `winbar_spec.lua`, `PlanPanel_spec.lua`, `status_line_spec.lua` 52/52.
  Standalone `fmt.zig` test root 47/47. Skipped/failing: `vex fmt --check
--root editor` still reports pre-existing legacy-brace indentation drift in
  18 files (including legacy braces in three touched files); `status_line.vex`
  is now clean; no claim it passes.
- **Remaining risks.** Migration inventory and automation subset are next;
  legacy brace blocks throughout editor and fixtures remain, so hard cutover
  is not done. Legacy brace-form text controls are no longer recognized as
  controls; a scan found none left in editor/tests. Do not mark the full
  redesign done.

### 2027-01-01 — h11, parser-marked legacy brace inventory

- **Decision.** Mark legacy brace-block open and close tokens during parsing
  with the `legacy_brace` token role and expose `vex inventory [--json] (--root
dir | files...)` emitting sorted opening-brace `path:line:col` or JSON
  `path`/`line`/`col`. Inventory covers every parser legacy block path, not
  only `parseBracedBlock`: blocks/functions, struct/enum/view/extern/store
  declarations, match braces, invariant braces, SVG legacy groups/match arms,
  and legacy attribute handler blocks. Import, map/struct literal and
  interpolation braces remain plain.
- **Rationale and alternatives.** Replaces temporary `/tmp` instrumentation and
  offset heuristics with deterministic parser marks; one inventory source feeds
  migration automation and the eventual deletion check. Rejected regex or
  lexical counting because nested braces and data literals were misclassified,
  and kept both open/close marks so balanced removal can be checked later.
- **Changed paths.** `engine/src/lang/vex/token.zig`, `parser.zig`,
  `parser_block_syntax.zig`, `parser_declarations.zig`, `parser_expr.zig`,
  `parser_svg.zig`, `parser_store.zig`, `main.zig`, `compiler_twins_test.zig`,
  `docs/vex/testing.md`, `docs/vex/ledger.md`.
- **Evidence and checks.** From `engine`: `zig fmt --check` on changed files;
  fresh-cache `zig build -j2 --cache-dir "$(mktemp -d)" test-unit test-vex
architecture --summary all` 37/37 steps and 463/463 tests passed,
  differential 30/30 with JIT off and on. From repository root: `vex check --root
editor` passed, `vex test --root editor` 116/116, targeted vusted 52/52,
  `git diff --check .` clean. Baseline inventory: editor 3390 blocks across
  90/90 files; fixtures 202 blocks across 32/41 files; repeated runs
  byte-identical and `--json` parsed 202 entries.
- **Remaining risks.** Inventory emits opening locations only; closing marks
  are recorded but not listed. Migration automation subset and hard cutover
  remain; pre-existing editor `vex fmt --check` legacy-brace indentation drift
  in 18 files remains. Do not mark the full redesign done.

### 2027-01-01 — h11, migration automation subset validated

- **Decision.** Add `engine/tools/migrate_legacy_braces.py` using parser-marked
  inventory JSON (now with paired closing brace `end_line`/`end_col`) to rewrite
  supported brace blocks to end syntax in place or as `--check` diffs, followed
  by `vex fmt`. Fail loudly on unsupported forms instead of guessing.
- **Rationale and alternatives.** Token-preserving edits keep trivia and make
  formatting the canonical final step; parser marks prevent touching map/struct
  literals, imports and interpolation braces. Rejected lexical whole-file
  rewrite and hand migration as non-reproducible; rejected silently skipping
  unsupported blocks because partial corruption is worse than a failure.
- **Changed paths.** `engine/tools/migrate_legacy_braces.py`,
  `engine/src/lang/vex/main.zig` (inventory JSON end locations), 13 editor
  files listed above, `docs/vex/testing.md`, `docs/vex/ledger.md`.
- **Evidence and checks.** Dry-run then apply on 13 files; zero inventory marks
  remain in subset and rerun `--check` empty; `vex fmt` on all 13; `vex check
--root editor` clean; `vex test --root editor` 116/116; bundle 41 files built;
  fresh-cache `zig build -j2 --cache-dir "$(mktemp -d)" test-unit test-vex
architecture --summary all` 37/37 steps and 463/463 tests, differential 30/30
  both JIT modes; `git diff --check .` clean. `vex fmt --check --root editor`
  drift files reduced 18 -> 17 (`canvas.vex` clean).
- **Remaining risks.** Script does not yet support match braces/arms, catch
  (`try ... catch` removal), else-if chains, bare brace blocks, attribute
  handlers, or comma removal in one-line struct/enum declarations; SVG legacy
  match/else-if likewise unsupported. Remaining inventory: 3350 editor blocks,
  202 fixture blocks. Hard cutover and legacy parser removal remain; do not
  mark the full redesign done.

### 2027-01-01 — h11, all .vex legacy braces migrated and script removed

- **Decision.** Complete the `.vex` migration with the parser-marked script,
  add canonical `do ... end` block expressions and canonical SVG `on:*` handler
  values (`{expr}` or `{do ... end}`), fix formatter mark tracking for inline
  if/do expressions, then delete `engine/tools/migrate_legacy_braces.py` once
  repository `.vex` inventory reached zero.
- **Rationale and alternatives.** Canonical `do ... end` is required by the
  syntax study for multi-statement expressions and catch/finally blocks;
  converting `on:*` statement handlers to `{do ... end}` keeps attribute braces
  as interpolation delimiters while removing braced handler blocks. Rejected
  keeping the migration script as permanent tooling because the user requested
  removal and hard cutover should leave no migration helper.
- **Changed paths.** `engine/src/lang/vex/{parser_expr,parser_block_syntax,
parser_svg,fmt}.zig`, `compiler_twins_test.zig`, all editor/fixture `.vex`
  files, `engine/bench/vex/workload.vex`, `engine/tests/lang/vex/rattle.vex`,
  `engine/tests/lang/vex/differential.lua` (handler input),
  `docs/vex/{testing,ledger}.md`, deleted
  `engine/tools/migrate_legacy_braces.py`.
- **Evidence and checks.** Fresh-cache `zig build -j2 --cache-dir "$(mktemp
-d)" test-unit test-vex architecture --summary all` 37/37 steps and 465/465
  tests passed; differential 30/30 JIT off/on; fixtures 840/96 both JIT modes;
  editor `vex check --root editor` clean; `vex test --root editor` 116/116;
  editor bundle built; `vex fmt --check --root editor` and fixtures clean;
  targeted vusted 101/101; repo `.vex` inventory zero outside build cache;
  `git diff --check .` clean. Live Neovim: reloaded bundle, attached fresh vex
  LSP, cleared messages; only expected compile-error fixture diagnostic.
- **Remaining risks.** Embedded legacy source in `differential.lua` and Zig
  parser/compiler tests still parses as migration input; legacy brace parser
  branches and positive brace fixtures remain for hard cutover; block-form
  constructs must reject with diagnostics before declaring the redesign done.

### 2027-01-01 — h11, hard cutover: brace blocks rejected

- **Decision.** Remove every legacy brace-block parser branch and reject former
  brace blocks with `brace blocks are removed; use 'end' syntax` at the opening
  brace. Delete the `legacy_brace` token role, `markLegacyBrace`, the
  `parseBracedBlock`/`parseFunctionBlock`/`parseLegacySvg*` helpers, and the
  `vex inventory` command (inventory is now permanently zero).
- **Rationale and alternatives.** Single-syntax cutover: keep one canonical
  `end` form, keep record/map/import/interpolation braces as data, and stop
  accepting migration-only block braces so drift cannot recur. Rejected keeping
  a compatibility switch or dual syntax.
- **Changed paths.** `engine/src/lang/vex/{parser,parser_block_syntax,
parser_expr,parser_declarations,parser_store,parser_svg,checker,token,main}.zig`,
  test harnesses and embedded sources (`engine/tests/lang/vex/{differential.lua,
boot.lua,hardening.zig,conformance.zig,generate.zig,duplicate.vex.in,
fault.vex.in}`, `engine/src/lang/vex/{compiler,compiler_twins_test,
checker_trace_test}.zig`), `docs/vex/{testing,ledger}.md`.
- **Evidence and checks.** Fresh-cache `zig build -j2 --cache-dir "$(mktemp -d)"
test-unit test-vex architecture --summary all` 37/37 steps and 465/465 tests
  passed, differential 30/30 JIT on/off, fixtures 840/96 both modes; `vex
check --root editor` and `vex fmt --check --root editor` clean; `vex test
--root editor` 116/116; bundle built; `git diff --check` clean.
- **Remaining risks and backlog.** The component/class reset (`component`,
  remove `editor.*`, class ownership), runtime mount/unmount and cancellation
  verification, enum binding-path and SVG parity audits remain. Do not mark the
  full redesign done.

### 2027-01-01 — h1 verified the cutover at `79bf1fc4`

- Updated the grammar and language guide for end-delimited blocks, match
  arms, error handling and SVG controls. Released the documentation claim.
- From `engine`, ran `zig build -j2 --cache-dir "$d/cache" --prefix "$d/install" test-unit test-vex architecture install --summary all` with a fresh temporary
  directory. All 43 steps and 465 tests passed. Differential cases passed
  30/30 in each JIT mode.
- From the repository root, the fresh Vex binary passed `check --root editor`,
  `fmt --check --root editor` and `test --root editor` (116/116).
  A temporary function with `end` passed. Its brace equivalent failed at
  the opening brace on line 1, column 8 with the migration diagnostic.

### 2027-01-02 — h12 and h1 migrated the function keyword

- Replaced Vex `fn` with `function` across the compiler, formatter, language
  server, editor, fixtures, generators and docs. Kept the old token solely
  for diagnostics. Preserved host keys and Zig syntax.
- Regenerated Tree-sitter with `tree-sitter generate --abi 14 grammar.json`
  and installed the parser locally. Restart Neovim to reload the parser.
- Added positive and rejection tests in `compiler_twins_test.zig`. Updated
  source offsets including paired bindings, trailing declarations and EOF.
- Fresh `zig build -j2 --cache-dir "$d/cache" --prefix "$d/install" test-unit test-vex architecture install --summary all` passed 43/43 steps and 466/466
  tests. Differential cases passed 30/30 per JIT mode. Editor check, format
  check, 116/116 tests and a temporary bundle build passed. Refreshed the
  workspace compiler. Released the claim. Resume the component fixture above.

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
