# Draft 09 — Memory and runtime

Provisional design for review. Builds on [memory guarantees](memory.md) and [values](values.md), [ownership](ownership.md), [reactivity](reactivity.md), [async](async.md), [components](components.md), [hosts](hosts.md) and [harness](harness.md). No measurement has been run. Every count, pause figure and pass/fail entry below is a procedure awaiting execution.

## 09.scope — What the runtime promises

The runtime guarantees observable copy behavior, command ordering and exactly-once release. LuaJIT decides when unreachable storage is reclaimed. No allocation count, collection deadline, heap size or native layout is promised. A later runtime must preserve the tests in this draft while choosing its own reclamation strategy.

Follow one activation through the [agent harness](harness.md). Mount creates view state and subscriptions. A key press queues an ID. Delivery resolves a live handler and may allocate a task and host request. Closing the panel invalidates registrations before releasing captures. Cancel panel-owned work and let client-owned work finish while another panel remains. Destroy the owner and drain outstanding completions before checking the final baseline.

## 09.counters — Baseline counters

Counters sample logical resources at explicit points. Each starts from a warm baseline taken after one mount-and-unmount cycle settles. Record the idle baseline and a second baseline with only the shared client alive. Compare like lifetimes.

| Counter                        | Where sampled             | Increments on | Decrements on      |
| ------------------------------ | ------------------------- | ------------- | ------------------ |
| Live class instances           | `destroy` return          | construction  | completed teardown |
| Registrations                  | `on_*` return             | acceptance    | revoke             |
| Subscriptions and derive edges | commit publish            | attach        | detach             |
| Live tasks                     | before starter invocation | registration  | final cleanup      |
| Timers                         | adapter open              | arm           | close              |
| Queued callbacks               | adapter enqueue           | enqueue       | dequeue or drop    |
| Host handles                   | adapter open              | open          | close              |
| Buffers, keymaps and listeners | host adapter              | install       | detach             |

Headless and mounted runs use the same logical counters. The mounted adapter adds the host counters and reports them through the same sampling interface. Counts are integers reported per phase. A count that cannot be sampled in a host is reported as unavailable, never as zero.

## 09.measure — Measurement procedure

1. Freeze the fixture set and the compiler revision. Record the backend: bytecode or readable Lua. Record the LuaJIT version and collector settings.
2. Run a warm-up mount, unmount and full collection. Sampling begins only after this baseline.
3. Run 100 mount, dispatch and unmount cycles per batch. Sample at acquisition, revocation and after the scheduled drain. Keep queued events pending across teardown in race fixtures. Bound the drain by a recorded step limit and fail with the pending IDs on exhaustion. Check live counts **before** forcing collection. Repeat with a fresh process and record the schedule seed.
4. Instrument allocation sites for views, handler closures, snapshots and tasks. Report creations per cycle separately from live counts. Sample Lua heap size at equivalent warm checkpoints before and after collection. Heap deltas alone cannot identify allocation volume. Investigate persistent growth across batches.
5. In a separate timing run, record monotonic timestamps around each instrumented collector interval. Report sample count, median, p95 and maximum duration. If collector intervals are unavailable, mark natural pauses unavailable. Report event-loop delays and timed forced collections separately. Neither measures natural GC pauses directly. Set budgets only after collecting baseline data.
6. Run the identical step list on both backends and through both paths, headless and mounted. Report agreement per case and list every divergence with its seed.

## 09.failure — Failure injection

The host adapter accepts a fault plan keyed by operation and call index. Inject allocation refusal at construction step k, operation failure at step k, error thrown during cleanup of item k, cancellation requested before the starter returns its hook, and synchronous reentry into destroy from a registration callback.

For each fault, expectations follow [ownership](ownership.md) and [async](async.md): exactly one release per acquired resource, reverse acquisition order, original error preserved and reported once, cleanup continuing after a cleanup failure, and counters returning to baseline after the final drain.

## 09.retain — Retention and weak-reference checks

Counters prove logical release. Retention needs independent evidence. After unmount and drain, keep the former client live and hold only a weak reference to the closed view's detached object. Force collection from a fresh stack frame with the frame's locals either cleared or confined to a function that has returned. Check the weak reference is collected. Repeat holding only a weak reference to the capture table.

Then destroy the client, drop strong references and check both objects. For a live panel change its binding to a replacement client before checking collection of the former client. Include a deliberately retained control. No production cleanup depends on collection.

## 09.cases — Paired unrun cases

Both backends, headless and mounted, all **unrun**.

| Case                             | Drives                           | Expected                                                               |
| -------------------------------- | -------------------------------- | ---------------------------------------------------------------------- |
| Repeated mount and unmount       | 100 cycles, one client           | Every counter back to baseline before GC                               |
| One panel closes                 | two panels, close one            | Subscriptions drop by one set, then baseline after second closes       |
| Cancellation during registration | destroy twice before hook        | One cancellation, baseline tasks and handles                           |
| Fault during cleanup             | cleanup item k throws            | Remaining releases run, original error reported                        |
| Drain after teardown             | late completion and queued token | Zero stale capture reads, handler entries, publications or late writes |
| Closed view collectability       | client kept live                 | Weak reference to view collected                                       |
| GC pauses under load             | ordered step list                | Pauses recorded per run, no threshold claimed yet                      |
| Reentrant destroy                | destroy from registration        | No repeated release, no deadlock                                       |

## 09.alternatives — Rejected or deferred options

- **Finalizers to release resources.** Rejected. Collection timing varies with collector mode and heap pressure. Release is driven by `defer` and owner teardown.
- **Reference counting for cycles.** Deferred. Graph cycles are the expected shape of instances and subscribers, so counting adds bookkeeping for a problem collection already handles.
- **Arenas or region allocation for sessions.** Candidate experiment for measured pause outliers. It changes layout without changing observable behavior, so it waits for pause data and needs a key, bound and release point.
- **Object pools for handles, registrations and tokens.** Candidate experiment for host churn. Identity and generation checks stay regardless.

Use [Draft 10](idioms.md) for language idiom and struct design review over the full draft set.
