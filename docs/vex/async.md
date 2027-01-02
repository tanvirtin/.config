# Draft 06 — Async work and cancellation

Design proposal. Extend the [transaction rules](reactivity.md) across
suspension and the [ownership rules](ownership.md) across queued delivery.

## 06.latest — Only the current request may publish

```vex
class Search(index: Index)
  state results: List<Hit> = []

  async(latest) function search(query: Text) -> !Void
    let hits = try await index.find(query)
    results = hits
  end
end
```

The owner keeps one current invocation per action. Starting B retires A
before asking the host to cancel A. Give every invocation a fresh identity,
even for identical queries. Check owner liveness, generation and task identity
when resuming and immediately before publishing. The existing
[async derive](../../editor/std/async.vex#L543) already advances a generation
before cancellation and [checks the pending task](../../editor/std/async.vex#L563).
Use owner lifetime here in place of subscriber count.

Each synchronous segment commits before suspension. Resume in a fresh
transaction. Failure discards only that segment's staged changes. Previously
committed values and external effects survive. An obsolete completion cannot
clear another task's pending flag, change results, report an error to the
current view or resume application code. Cleanup still runs.

## 06.register — Cancellation during acquisition

The [host bridge](../../editor/std/async.vex#L448) invokes a starter before
receiving its optional cancellation hook. Test synchronous reentry explicitly.

1. Allocate a revocable registration before invoking the starter. A queued
   callback retains the registration with detachable captures.
2. Let exactly one terminal transition win. On cancellation mark revoked,
   detach application captures and request cancellation once. If the hook
   has yet to arrive, record the outstanding request.
3. When the starter returns, install its hook only for a pending operation.
   If already cancelled, invoke the returned hook immediately once. Ordinary
   synchronous success consumes no cancellation hook. An adapter requiring
   release on every exit must register a separate unconditional release.
4. Run scope cleanup in reverse acquisition order. Repeated cancellation,
   duplicate completion and reentrant destruction must never repeat release.
   Report cleanup failures separately and continue remaining releases.

## 06.stream — Ordered delivery

A streamed turn accepts multiple chunks and one terminal outcome. Bind each
delivery to the original turn. A stop revokes pending approvals before
transport cancellation. A replacement turn gets a new identity. Preserve
chunk order inside a frame even when notifications are batched. See the
[harness replay](harness.md#first-replay-fixture).

## Pending verification

Run both backends under deterministic scheduler permutations. Start A then
B, finish B first and deliver both late success and late failure variants
for A. Expect only B's results. Start C, destroy its owner twice during
registration, return the hook, then drain the queue. Expect one cancellation,
zero publications and baseline live captures, tasks and host handles.
Repeat with synchronous success before the hook and expect zero cancellations.
Record failing seeds. External cancellation result syntax remains open.
Apply [R2](review.md#r2--release-admission-only-after-the-adapter-is-safe)
on starter failure and on normal exit. The adapter acknowledges drain even
when a failed starter returned no hook. A timeout quarantines the slot.
Revalidate task identity before invoking every subsequent starter.
