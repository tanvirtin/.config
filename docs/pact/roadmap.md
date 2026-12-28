# Pact implementation roadmap

**Goal.** Describe the whole user-facing Tin application in Pact, down to
how someone interacts with a component, what operation they request and
how the result changes the screen. Build the component library in Pact
itself. Keep Neovim usable at every milestone.

**Current status.** [The workspace](workspace.pact) is a design sketch.
[The native experiments](../pact.md#experiment-record) tested hand-written
Blood functions. No Pact program runs yet. Start at M1. Advance when the
demonstration passes and another developer can reproduce it.

## What fully described means

Pick any gesture and trace it in both directions. A reader should find
the component, state, action signature, service owner, possible failures
and what happens if the result arrives late. A headless test should be
able to drive that path using a recorded service. The real service must
also pass the same observable contract.

For example, follow a single hunk from selection to staging.

| Layer | What it owns | Evidence |
| --- | --- | --- |
| [Bindings](bindings.pact) | Lowercase s in a mutable diff means stage the selected hunk | The key has no staging effect in a revert preview |
| [Git view](git.pact) | Render the patch, capture its identity and revision, show pending or failed state | Changing selection cannot redirect a pending action |
| Application contract | A stage request carries repository, file, hunk, revision and request identity | A second activation while pending cannot issue a second request |
| Git service | Check authority and freshness at the write boundary, apply the intended change or reject it | An isolated repository shows exactly the expected index diff |
| Reconciliation | Publish current state, associate the reply with its request and invalidate affected views | A late reply cannot move focus or restore obsolete rows |

The current Git sketch only covers part of this table. A disabled button
cannot establish freshness. If the host cannot detect concurrent index or
worktree changes at the mutation boundary, stop before enabling writes.
Treat the index, disk and unsaved editor text as distinct inputs.

### Grow the library from the application

Start with the smallest host operations for reading state, placing text,
collecting input, scheduling work and dispatching actions. Write reusable
controls, lists, trees, forms, layouts and painters above those operations.
Use them to build Search, VGit, the agent workspace and the Tin control
panel. Lift a component into a shared package when a second consumer can
use the same behavior without a collection of feature flags.

A useful independence test is to import the patch viewer in a transcript
without also importing repository mutation commands. Another is to use
the same input in a search box and composer without sharing draft state.
No built-in compiler branch should recognize a Git hunk or agent session.

## Migration policy

Build the first Pact compiler in Zig. Lower trusted source to a typed
intermediate representation (IR) and emit Lua for Neovim. The existing
Zig CLI remains the service provider throughout M1–M7.

### What a port must preserve

Pact defines observable behavior. Use idiomatic Zig internally, including
tagged unions and explicit allocation lifetimes. Keep allocator choices,
pointer identity, enum ordinals and native struct layouts private. Represent
component identity with logical keys. Make event order, state transitions
and requested effects explicit before calling the host.

Start a shared conformance suite in M1. Each case pairs source and input
events with expected observations or a diagnostic code and source span.
For the repeated diff, assert keyed rows after each event and after remount.
For M3, replay the same out-of-order completions through the runtime and
verification model. Include an intentionally broken guard that must yield
a counterexample.

A Rust port or a new verifier can take one operation at a time. Run both
implementations on those cases, compare observable results and investigate
every difference against the language rules. Matching generated Lua text
is unnecessary. Add a versioned exchange format only when a second consumer
needs it. A passing suite establishes agreement on the cases exercised.
Any proof must still name its model, assumptions and bounds.

For each production migration, identify the handwritten presentation code
that can disappear. Compare both paths against the same behavioral tests,
switch callers, then remove the old path and temporary comparison glue.
Keep shared editor services. For example, moving tool rows into Pact should
retire their Lua formatting while retaining window following and history.
A demo with two permanent implementations counts as an experiment.

## Milestones

### M1 — Render one real view

Follow the [first build](../pact.md#first-build) with [tools.pact](tools.pact).

1. Capture the Lua tool projection after each event in the repeated-diff
   and update-first failure scenario. Keep a fresh history rebuild as a
   second reference. Record the revision and fixture before porting.
2. Resolve names and types with source spans. Lower keyed rows into the
   typed IR and generate Lua. Run the same generated projection headlessly
   and through the Neovim adapter.
3. Mount in two splits. Edit the template to change the output. Introduce
   an invalid field, then repair it while the stream continues.

**Pass when** changing only Pact changes the view, one diff appears,
the failed call remains visible, both readers keep their intended positions,
and invalid source leaves the previous view intact. Keep direct Lua as the
reference. Record how much host code was required.

### M2 — Build a reusable reactive component

Extract the test runner from [surfaces.pact](surfaces.pact). Add imports,
typed parameters, local state, derived values, keyed children and named
events in the order this component needs them. Mount it twice on one feed.
Start with full reevaluation as the reference for incremental rendering.

**Pass when** separate filters stay independent, expansion follows a failure
through reorder, progress does not reset input, remounting never reruns
tests and the last unmount releases the feed. The same component must work
inside a reply and in a pinned panel. Reject import cycles with source spans.

### M3 — Verify asynchronous search

Use [search.pact](search.pact) to build the first checked transition model.
Introduce an explicit state transition that returns the next state and
requested effects. Execute effects through the host. Run the same transition
with a controlled event source during verification.

**Pass when** the verifier finds the deliberately broken stale-result case
below and the corrected version survives exhaustive exploration within
the stated bounds. Replay the counterexample through the real Neovim
adapter. Check cancellation, focus restoration and a hidden or closed picker.

### M4 — Rebuild the VGit experience

Start with [attached gutters](git.pact), then share patch presentation
across blame, history, status, split and unified diffs, and [review](review.pact).
Keep the existing VGit bridge during migration. Add staging and conflict
actions individually after the read-only paths pass. Preserve existing
confirmation semantics for destructive operations.

**Pass when** the staging trace above works against a temporary repository,
the stale variant rejects the write, and a split containing unsaved changes
retains its bytes, undo history and foreign marks. Test staged and unstaged
edits to the same file. Exercise dismissal and reactivation mid-request.

### M5 — Run the agent workspace

Compose [sessions](sessions.pact), [transcript](transcript.pact),
[composer](composer.pact) and [requests](requests.pact) through the current
[client contract](../../environment/config/nvim/lua/agent_ui/client/README.md).
Replay the same workflow through native and external agent fixtures.

**Pass when** a user can search, compose from a result, steer a run, inspect
a child request, refuse it, review edits, cancel and resume. A late send
acknowledgement preserves newer draft text. Replayed and synthetic actions
cannot grant permission. Compare input latency with the existing UI under
streaming load, including completion, scrolling, resizing and cancellation.

### M6 — Let agents author live applications

Start with a curated component and a restricted model projection. Then
accept generated Pact through the same checked plan used by trusted views,
with a bounded interpreter and an explicit capability set. Provide host
controls to inspect, pause, pin, dismiss and save the source.

**Pass when** a generated test panel keeps working after model disconnection,
reports a bad edit at its source location and cannot access a sibling session,
load native code, forge consent or exhaust the event loop. A saved panel
requires fresh authority when reopened. Repeat with graphics disabled.

### M7 — Cover Tin operations and prove replaceability

Use [operations.pact](operations.pact) to present actual service results.
Inventory every entry in the [CLI router](../../engine/src/router.zig).
Classify each as a read, supported preview and apply pair, or delegated
command. Start with artifact export. Cover configuration, recipes, links,
locks, MCP projection, installation and upgrades without inventing previews.

**Pass when** every entry has an owner and a tested outcome or explicit
delegation. Compare exit status, diagnostics and filesystem effects against
the existing CLI in isolated homes. A broken artifact link must leave the
last exported files intact. Swap in a recorded provider without editing the
view. Any replacement service must pass the same contract.

### Long-term experiment — Typed build recipes

After the UI migration, explore replacing YAML recipes with typed builds.
Choose the implementation language when the experiment starts. Start
with the [Neovim recipe](../../environment/recipes/neovim.yml). Express its
platform guard, pinned revision and installed-version check as a typed plan.
Keep Pact responsible for presenting progress and requesting actions.
The build must also work from a clean shell without Neovim.

Use [Zig recipe execution](../../engine/src/core/recipe.zig) as the reference.
Compare ordered actions with recorded probes on macOS and Linux, then run
both paths in separate disposable homes. Check a clean install, a repeat
run, a failed build and retry. Verify exit status, files and revision markers.
Test bootstrap on a machine without the candidate toolchain installed.

Retire a YAML recipe once its replacement covers every caller, including
validation and bootstrap. Keep one authoritative definition per build.
Audit remaining YAML consumers separately before removing parser support.
Replacing Zig across Tin is a later decision per CLI operation under M7's
contract. Recipe parity alone says nothing about links, locks or upgrades.

### Parallel experiment — Programmable rendering

After M2, compile [paint.pact](paint.pact) for a trusted package. Compare
every RGBA byte and dirty bound against the Lua reference. Include clipping,
prepainted surfaces, a mid-frame failure and text fallback. Measure packing,
submission and visible latency separately. Keep this independent of the
text-first milestones. Discard a failed frame before presenting it.

**Adopt only if** the result improves a measured workload or enables a
required capability, preserves input responsiveness and justifies the
additional build and deployment cost. Camera and particles had different
results. Do not extrapolate one kernel's result to the entire application.

## Verification starts with a counterexample

Proposed first property: a completion can publish results only for the
current open mount and current query generation. Compare identities even
when two queries have identical text.

| Event | Expected result |
| --- | --- |
| Open mount A, issue query 1 for foo | Request A1 pending |
| Change to bar, then back to foo | Request A3 current |
| Complete A3, then A1 | A3 remains visible |
| Close A, reopen as B, issue query 1 for foo | B1 current |
| Complete A2, then deliver a duplicate A1 | Neither completion changes B |

For the first finite model use two mount identities, three query generations
per mount, two query strings and a finite set of result tokens. Include
dismissal, cancellation, repeated delivery and completion in arbitrary order.
Exercise nonempty successful traces too. A picker that rejects every result
satisfies the stale-result rule while being useless.

Start by accepting results on text equality alone. Save the shortest failing
trace the checker finds. Repeat with the mount and generation guard. Inject
a second defect by dropping the mount check. Replaying both failures should
exercise production transition logic. Report visited states, explored edges,
bounds, assumptions and any timeouts. A timeout is inconclusive.

Use the [Blood verification library](https://github.com/anomalyco/blood/tree/v0.0.25/pkg/verify)
as a research reference. Require a reproducible build and replay before claiming
integration. If a separate model is necessary, compare each trace against
the runtime and state the abstraction gap. A finite result applies only to
that model. Filesystem races, adapter behavior and real input latency require
independent tests.

## First handoff

Run the current reference from the repository root.

```sh
make -C environment/config/nvim test-file FILE=lua/agent_ui/transcript/view_spec.lua
```

The first change should add the event fixture, recorded expected tool
projection and one repeatable comparison command. Keep the existing app
available while implementing each slice. Before switching a production
path, run the [affected suites](../pact.md#first-build) and get a fresh
review when available.

For each milestone leave a runnable demo, a regression that fails on the
previous defect, the measured cost, the decision and the next unresolved
question. Update the status above only after reproducing the evidence.
Retire a superseded path once its callers and failure behavior are covered.
