# Draft 05 — Reactivity

Provisional design for [draft 01](values.md) and [draft 02](types.md), in
[syntax](syntax.md). No syntax or compiler coverage is claimed. Teardown and
liveness boundaries are assumptions from [draft 04](ownership.md).

## 05.commit — One transaction, one publication

A synchronous command starts a transaction. Nested calls join it and read
their own staged writes. Compute the candidate derives, check invariants,
then publish the consistent snapshot. Notify once per changed instance.
Observer writes across the connected graph start later transactions after
the entire delivery batch ends. Carry the originating input across scheduler
ticks. Follow [R3](review.md#r3--bound-reentry-across-instances-and-suspension)
for cascade limits and cleanup progress.

In [cycle](syntax.md), changing B from allow to ask takes the count from
one to zero. Both panels see the new decision and count together.

| Event in one transaction           | Observable result                                |
| ---------------------------------- | ------------------------------------------------ |
| Two writes to `allow_count` inputs | One notification; committed values only.         |
| Nested write rejected by a check   | Original value and prior count; no notification. |
| `cycle` on a removed id            | `false`, no write, no notification.              |

## 05.rollback — Reject staged changes

Failure discards staged fields, derived values and subscription changes.
Keep prior edges and notify nobody. Host effects already performed cannot
be undone this way. Each async continuation needs a fresh transaction.

## 05.diamond — Consistent reads

Let `a = x + 1`, `b = x * 2` and `total = a + b`. Changing x from 1 to 2
changes (a, b, total) from (2, 2, 4) to (3, 4, 7). Observers never see 5
or 6. Computing each derive once is an optimization target.

## 05.cycle — No cycles at runtime

A same-class derive cycle is a compile error (uncovered witness). A
cross-instance cycle through borrowed state is rejected at commit with an
explicit cycle error; the transaction rolls back. Definition order or a
runtime visit count never resolves a cycle.

## 05.edges — Switch dependencies, release on teardown

A derive or component render records the `(instance, bit)` reads it actually
performs. Re-evaluation reconciles edges: reads dropped this pass detach, new
reads attach, before publish. Subscription count never grants lifetime.

Switch a panel from client A to B with the same count. Replace the edge
even when the count stays constant. Changing A now has no effect. Changing
B updates the panel. Unmount releases the remaining edge.

Assume revoke precedes cleanup and owners release owned children; borrowers
never destroy. A destroyed instance refuses reads and writes and receives no
notifications. A revoked or late completion is rejected at publication by
identity and generation, not by a pending flag alone.

## 05.optimize — Semantics first

Baseline is the copying reference. Batch writes, compare changed fields
before entering the outbound mask, and reuse topological order only when they
preserve identical observations under both backends. A bitmask, edge cache or
shared-storage scheme needs its own key, invalidation rule, bound and release
point.

## Checks

Both backends: batch one notification; a rejected edit is atomically
unchanged; diamond publishes only the final value; cross-instance cycle rejected
and rolled back; dependency switch observes only B and retains no old edge;
revoke, destroy, then late completion leaves no access and no retained owner.
Fixtures and measurements are outstanding.
