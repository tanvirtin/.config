# Stage 3 edge-case review

Independent DeepSeek review of the [applications](applications.md) against
the [specification](specification.md) and [roadmap](roadmap.md#pre-m6-language-reset).
h37 reviewed authority and replay, h38 lifetime and cancellation, h39 language
rules and h40 reactive delivery. h19 checked the findings against the sources.
These are proposed contracts and regression cases. No runtime case has run.

## Proposed resolutions for implementation review

### R1 — Commit before an irreversible send

The original A1 called consume and then a fallible adapter. If dispatch wraps both in one
transaction, sending may succeed remotely and a local failure may restore
the pending permission. A second click can then send it again.

Propose two explicit steps. The session commits consumption and records a
unique effect ID. Only a successful commit may enqueue a send. Recheck the
turn, authority and effect identity before sending. An ambiguous result marks
the effect indeterminate and cannot automatically retry. Replay has no send
authority. Exactly-once remote execution would require adapter deduplication.

**Check.** Abort commit and expect zero sends. Then accept the send remotely,
enqueue a duplicate and stop from inside the adapter, and throw locally.
Expect one send attempt, no nested dispatch, no restored grant and one
terminal outcome. A later error cannot overwrite an already committed stop.
Revoke authority between commit and send and expect zero sends.

**Resolution.** [A1.1](applications.md#a11--separate-a-decision-from-its-effect)
returns data to the transaction runner. Only a committed record can reach
the adapter. Calling perform from inside decide_command would lose this
boundary. Reject that arrangement in the harness contract. No general
compiler inference of host effects is assumed.

### R2 — Release admission only after the adapter is safe

The starter may enqueue an update and fail before returning a hook. The
caller cannot revoke a handle it never received. Install a detachable guard
before calling the host. On synchronous failure invalidate it, unwind partial
host acquisitions and signal completion of cleanup. Attempt cancellation
only when cancellation won. An unconditional release is a separate action.

**Check.** Inject failures during subscribe and drive separately. Deliver
the queued update during cleanup. Expect no access to detached captures,
one release per successful acquisition and no invocation of a missing hook.
A logical lease release must leave an unisolated draining transport occupied.
At the drain limit report pending IDs and quarantine the slot. Never reuse
it on timeout alone. Require baseline counts after acknowledged drain.

**Resolution.** The pool allocates a unique lease generation before startup.
The adapter owns the drain acknowledgement. It can acknowledge synchronously
when no host work escaped. Otherwise it must confirm the old source is
detached, no in-flight frame holds a borrower and remaining queued tokens
are inert. Release capacity only when **both** logical release and matching
acknowledgement have arrived, in either order. Consume each generation once.

| Event order                           | Slot and ownership outcome                                                                             |
| ------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| Acquisition rejected                  | No lease, callback or release obligation                                                               |
| Failure before host entry             | Pool records no attached source. Logical release frees the slot.                                       |
| Enqueue then fail before hook         | Invalidate guard and detach captures. Adapter unwinds and acknowledges independently of hook delivery. |
| Ack then release, or release then ack | One capacity increment after the second signal                                                         |
| Timeout then late matching ack        | Keep slot quarantined until both signals. Report timeout once.                                         |
| Duplicate or stale ack after reuse    | No change to the current occupant                                                                      |

Configure a finite drain deadline per adapter and a deterministic step limit
in tests. Timeout closes admission for that slot and reports pending IDs.
Keep only bounded transport bookkeeping after detaching user captures.
If a live frame still holds a borrow, prevent destruction of its referent,
report the outstanding frame and require adapter shutdown or confirmed
quiescence. Never claim reclamation on timeout. A verified source shutdown
can acknowledge drain. Reopening a slot by elapsed time alone is unsafe.

### R3 — Bound reentry across instances and suspension

S5 defers observer writes. Clarify that this extends across clients in the
same publication batch. Snapshot subscriptions, finish delivery to remaining
eligible observers, then start the next transaction. Revalidate owner and
generation at each suspension before invoking another starter. Revocation
detaches queued captures immediately. Active frames release on return.

**Check.** A's first observer writes B and its second reads B. The second
sees the previous B, followed by one B publication. Destroy the task owner
during a segment's publication before its next starter. No new starter may
run after revocation. If already in flight, a late hook runs once and the
task cannot resume user code. Test both with a finite dispatch budget.

**Resolution.** One scheduler per connected reactive graph owns publication.
Observers share this boundary even across panels or sessions. Cross-scheduler
updates carry immutable values through a queue. They cannot mutate another
graph directly. Each batch delivers the current snapshot to eligible readers
before processing deferred commands in enqueue order.

Tag every deferred command with its originating input and share one counter
across all branches of that input. Check and debit the counter before each
deferred command begins, including attempts that fail or make no change.
This bounds failed retries as well as successful publications. Never charge
another input for that work. Keep effect records private to the runner.
A derive cycle within one transaction instead fails before publication.

Set a finite work budget per tick and a separate finite cascade limit per
originating input. Yield at the tick budget while preserving the queue and
origin across ticks. At the cascade limit, stop scheduling further writes
from that origin, discard its remaining uncommitted observer commands and
report the observer chain once. Finish delivery for the last committed
snapshot. Keep unrelated inputs, cleanup and cancellation runnable.
A feedback loop must never erase a committed send or bypass revocation.

**Small counterexample.** With a two-command cascade limit excluding the
initial input, A publishes, its observer queues B, and B queues A. Commit
both deferred commands. Reject the next B, report A → B → A → B once,
then process an unrelated input C. A one-command tick budget must produce
the same committed prefix as a larger budget. Repeat with C already queued
before A exhausts its allowance. C must still commit once. Branch twice
from A and verify both branches share the same allowance.

## Additional regression cases

| ID  | Trigger                                                                                 | Required result                                                                                                                                        |
| --- | --------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| R4  | Reuse a pool slot and request label P for turn B. Deliver A's old answer.               | B remains waiting. Validate a non-reused turn identity independently of slot number. Define exhaustion behavior before selecting an ID representation. |
| R5  | Evaluate consume twice in one transaction before publication.                           | Each match reads the staged subject once per evaluation. Return true then false. Rollback schedules no send.                                           |
| R6  | Change the callback passed to subscribe from Void to !Void.                             | Reject the unhandled error at the callback boundary. Require local handling or an explicitly fallible adapter.                                         |
| R7  | Combine `.running` and `.waiting(request)` in one alternative pattern.                  | Point at the missing binding. Use separate arms or discard the payload on both paths.                                                                  |
| R8  | Delete selected B, reinsert B, then deliver an old activation. Compare filtering alone. | Reject stale delivery on both paths. Use the G1 selection and focus matrix.                                                                            |
| R9  | Close mounts while a callback is queued.                                                | Revoke the stream first, close mounts, destroy the turn and request lease release. Count exactly one release for each.                                 |

R4, R7 and R9 check existing protections. The review found no reversed
defer order in A1. The stream defer is registered last and runs first.
A stale key or reuse of a pool slot does not by itself imply an identity
collision. G1 settles R8.

## Second independent review

Five native DeepSeek reviewers read the same Stage 3 plan after the R1–R3
revisions. These are proposed gates for specific implementation slices.
The schedules are unrun. No existing runtime defect is inferred.

### G1 — Distinguish replacement from an edit

h43 identified an ambiguity in [A2](applications.md#a2--snapshot-and-two-mounts).
Starting with selected and focused B, compare two transactions with identical
final keys and values. One edits B in place. The other removes B and inserts
a different B under the same key before commit. A final membership check
cannot tell them apart. A fresh registration alone cannot tell the renderer
when it should replace the row.

**Decision.** Equal committed keys guarantee continuity. The source assigns
non-recycled logical IDs, independent of display labels. Supply a fresh ID
on replacement, including wholesale refresh without proven continuity.
[The panel](components.md#07props--two-panels-one-client) derives selection
by testing its last choice against the full source. Distinguish source ID
from mount generation. The latter expires even on temporary removal.

| Schedule                                         | Selection and focus                                                     | Old queued activation                       |
| ------------------------------------------------ | ----------------------------------------------------------------------- | ------------------------------------------- |
| Edit or reorder the same incarnation             | Preserve both on B                                                      | Resolve current handler if still registered |
| Filter out B, then reveal B                      | Keep selection, move focus to the panel and avoid stealing it on reveal | Reject the old mount generation             |
| Delete B and commit, then reuse its label        | Clear selection and move focus to panel                                 | Reject before capture access                |
| Replace B in one commit with a fresh incarnation | Same as deletion, even with identical display data                      | Reject before capture access                |
| Roll back the replacement                        | Preserve B and its registration                                         | Deliver once if otherwise eligible          |

Check both panels independently. The pure membership derive runs before publication. A key alone cannot validate an event.

### G2 — Test the boundary of authority

h45 and h47 reviewed [R1](#r1--commit-before-an-irreversible-send).
Use one serialized claim point that checks current authority and marks
the record claimed without calling user code. No suspension or callback
between claim and adapter entry. Inject revocation on both sides of this
point. Before claim expect zero sends. At adapter entry a reentrant revoke
queues behind the current attempt. Expect one attempt and zero retries.
Record claim order and adapter entry separately so a missing check fails.

Commit stop while an earlier frame is live, then make transport cancellation
throw. Reject subsequent publication by the stale frame even though the
frame may finish cleanup. A stopped turn stays stopped. Capacity remains
occupied until release and matching drain acknowledgement. This tests
execution ordering without requiring remote cancellation to be atomic.

### G3 — Assign failed registration cleanup to the adapter

h45 and h46 checked [R2](#r2--release-admission-only-after-the-adapter-is-safe).
If subscribe queues an update and throws, the caller has no registration
to revoke. Require the adapter to make the queued token inert before exposing
failure. Deliver it during unwinding and again after teardown. Expect zero
capture reads, one effective drain acknowledgement and no early slot reuse.
Try acquiring the only slot during quarantine, then after acknowledgement.
Only the second attempt can succeed after logical release. Do not block an
independently isolated slot merely because it shares the endpoint name.

### G4 — Preserve committed work under feedback limits

h46 and h47 checked [R3](#r3--bound-reentry-across-instances-and-suspension).
R3 already protects committed effects. Add the missing combined test. Commit
an answer on the last permitted observer command. Exhaust its cascade with
another write while unrelated input C waits. Repeat with tick budgets one
and two. The committed record must reach a terminal disposition exactly once,
C must commit once and the rejected write must produce no new record.
Repeat with authority revoked before claim and expect suppression instead
of sending. Repeat with stop and verify cancellation cleanup still runs.

**Decision.** Stamp each effect with the originating input. Adapter echoes
inherit that origin and its remaining budget through the callback registration,
including delayed echoes. Track per-operation correlation for multiplexed
streams. Only an independently identified external input starts a new budget.
For an uncorrelated feedback channel require isolation or reject the binding.
Never guess by matching payloads. Hold the counter until all linked commands
and registrations finish or are revoked. Keep only detached bookkeeping
during drain. Bound outstanding origins by the runner's admission limit.

At exhaustion reject only further observer commands for that origin.
Committed effects still get a fair runner turn and a recorded disposition.
Terminal completion, revocation, release and cancellation always progress.
Writes triggered by their observers remain budgeted. Test a delayed echo
after a tick yield beside an unrelated click with identical text. Only the
click starts a new allowance.

### Compiler controls

h44's examples do not block the current source. A1.1 covers every declared
Effect variant. Add a fourth variant and expect an uncovered-case diagnostic
at perform. A wildcard would hide that regression. The harness explicitly
types phase. Remove the annotation and supply two possible enum types for
the same shorthand variant. Expect an annotation request at the initializer.

## Handoff

G1–G4 are settled for design. Keep their schedules as unrun tests for
the corresponding implementation slices. Use [D1–D5](specification.md#review-gates) for the language fixtures.
