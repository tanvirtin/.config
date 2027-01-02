# Stage 3 — Reference applications

Proposed source under [S1–S6](specification.md). These are design fixtures.
All headless, mounted, Lua and bytecode executions remain unrun. Names such
as Pool, Transport and PanelHost stand for application adapters.

## A1 — One turn from admission to drain

Start with [Turn, Phase, Update and Command](harness.md). Add these methods
inside Turn. Its constructor receives a session-unique `id: Number`. This
fixture accepts one outstanding ask, with a fresh request ID per ask.
Reject overlapping asks and reused IDs at ingestion before calling receive.

```vex
function consume(expected: Number, key: Text) -> Bool
  if id != expected then return false end
  match phase
    case .waiting(request) if request.id == key => do
      phase = .running
      true
    end
    case _ => false
  end
end

function stop(expected: Number) -> Bool
  if id != expected then return false end
  if not active then return false end
  phase = .cancelled
  true
end
```

### A1.1 — Separate a decision from its effect

The session serializes input. Validate the originating registration and
authority at dequeue. Split the former dispatch function into a synchronous
decision and an adapter operation. No new language keyword is needed.

```vex
enum Effect
  send(turn: Number, request: Text, allow: Bool)
  cancel(turn: Number)
  dismiss(item: Text)
end

function decide_command(turn: Turn, command: Command) -> Effect?
  match command
    case .answer(id, key, allow) => do
      if turn.consume(id, key) then
        return some(.send(id, key, allow))
      end
      none
    end
    case .stop(id) => do
      if turn.stop(id) then return some(.cancel(id)) end
      none
    end
    case .dismiss(item) => some(.dismiss(item))
  end
end

function perform(port: Transport, effect: Effect) -> !Void
  match effect
    case .send(id, key, allow) => try port.answer(id, key, allow)
    case .cancel(id) => do
      port.revoke(id)
      try port.cancel(id)
    end
    case .dismiss(item) => port.dismiss(item)
  end
end

```

The session runner supplies the boundary between these functions.
`decide_command` is the root of an S5 transaction. Its optional result is
private until commit. Stage a send under the session lifetime, turn ID and
request ID in the same commit as consumption. Reserve record space before
commit. A failed commit discards both writes and never schedules perform.
A committed stop invalidates pending sends and incoming delivery immediately, even if host
cancellation later fails. Cancellation uses the original transport binding.

Only the runner may call `perform` for a live committed record outside
the transaction. Serialize revocations and claims on the same runner.
Check current authority, turn identity and transport binding and mark the
record claimed in one indivisible step. No user callback, yield or queue
pump may occur between check, claim and adapter entry. A prior revocation
suppresses the attempt. Revocation at adapter entry cannot recall it. Reentrant callbacks enqueue work. They cannot
claim the same record. A failed authority check suppresses the send and
terminates the wait locally without restoring permission. Closing a view
after a valid decision does not undo it. Closing the session revokes it.

```vex
component Approval(turn: Turn, queue: Commands)
  match turn.phase
    case .waiting(request) =>
      <Button on:activate={queue.answer(turn.id, request.id, true)}>
        <Text>{request.title}</Text>
      </Button>
    case _ => <Empty />
  end
end
```

Both views enqueue commands. Neither issues grants. The transport checks the
effective capability at the effect boundary. If sending an answer fails,
record a terminal transport error for a still-active turn and revoke outstanding work.
Never restore the consumed grant or automatically retry an ambiguous send.
A cancellation error leaves the turn stopped. Replay reads committed history
without recreating the queue or invoking perform. The first terminal state
wins. A late transport error is diagnostic only. The fixture guarantees at
most one local attempt per answer, including a denial. It makes no claim of
remote exactly-once execution.

| Schedule                                      | Committed state                                     | Adapter observations                                           |
| --------------------------------------------- | --------------------------------------------------- | -------------------------------------------------------------- |
| Stage P, fail validation                      | Waiting for P, no effect record                     | Zero sends. A fresh command may try again.                     |
| Commit P, revoke authority, run effect        | Consumed, suppressed                                | Zero sends. No pending grant.                                  |
| Commit P, adapter accepts then throws         | Consumed, outcome unknown                           | One attempt. Replay and duplicate clicks add zero.             |
| Adapter synchronously queues stop, then fails | Failure recorded once, later stop cannot replace it | No nested dispatch. No retry.                                  |
| Stop commits before a late send result        | Cancelled                                           | Record late failure separately. No second terminal transition. |

### A1.2 — Keep the lease through drain

```vex
async function run_turn(pool: Pool, port: Transport, views: PanelHost) -> !Void
  let lease = try pool.acquire()
  defer lease.release()
  let turn = Turn(lease.turn_id)
  defer turn.destroy()
  let mounts = try views.attach(turn)
  defer mounts.close()
  let stream = try port.subscribe(turn.id, function(update) => turn.receive(update))
  defer stream.revoke()
  try await port.drive(turn.id)
end
```

The session owns this task. Admission reserves capacity atomically. A
rejected acquisition creates no turn. A reused lease slot still gets a fresh
turn ID. The fake host attaches zero views. The Neovim host attaches two
views sharing the same session queue. Failed second attachment closes the
first. Closing just one view cannot cancel a client-owned request.

The [D4](specification.md#d4--bound-a-retained-callback) adapter signature is
`subscribe(id: Number, registered deliver: function(Update) -> Void) -> !Registration`.
The adapter installs the guard before entering the host. Queue arrivals with
original identity even during registration. Before returning failure the
adapter must invalidate queued tokens and detach their captures. No stream
defer exists on this path. The adapter still owes a drain acknowledgement.
On success revoke before unmount and before destroying Turn. An already
running callback finishes before its borrow ends. A queued callback checks
revocation before accessing captures. The parent outlives the task. The
pool retains admission through transport drain even when logical release
was requested. Use the [R2 release contract](review.md#r2--release-admission-only-after-the-adapter-is-safe)
even when startup fails before the caller receives a registration.

| Input in both runs                                      | Required result                                                                     |
| ------------------------------------------------------- | ----------------------------------------------------------------------------------- |
| A emits text and asks P. Two answers enter the queue.   | One consumption and at most one adapter send. The mounted run uses different views. |
| A asks Q. Stop A, close one view, then deliver Q.       | No send for Q. The surviving view sees cancellation before teardown.                |
| Admit B. Deliver A's old chunk, failure and completion. | No append, phase change, grant or release against B.                                |
| Replay history twice, destroy twice and drain.          | Identical projections, zero replay effects, counts at [baseline](runtime.md).       |

## A2 — Snapshot and two mounts

Use [Permissions](specification.md#s1--read-and-change-a-value) and the
[panel](specification.md#s5--publication-events-and-tasks). The fixture
adapter waits for each activation to finish. Headless mounts simulate the
same command boundary.

```vex
function exercise(host: PanelHost, initial: List<Rule>) -> !Void
  let client = Permissions(initial)
  defer client.destroy()
  let left = try host.mount(client, "")
  defer left.close()
  let right = try host.mount(client, "b")
  defer right.close()
  let before = client.rules
  left.close()
  try host.activate(right, "b")
  host.compare(before, client.rules, client.allow_count)
end
```

Given hidden A denied and visible B allowed, compare B before and after.
Expect allow then ask, unchanged A, count zero and one surviving publication.
A direct miss returns false. A stale activation never calls cycle. Preserve
selection when only the filter changes. Use [present_id](components.md#07props--two-panels-one-client)
over the full list. Replace B with another row labelled B in the same commit
or a later one. The new rule must have a fresh ID. Focus returns to the panel,
selection becomes absent, and the old activation causes no further publication.
Run the edit, filter and rollback controls from [G1](review.md#g1--distinguish-replacement-from-an-edit).

## A3 — Replace a search

```vex
class Search(index: Index)
  state results: List<Hit> = []

  async(latest) function search(query: Text) -> !Void
    let hits = try await index.find(query)
    results = hits
  end
end
```

Use a controlled [starter](async.md). Start A then B with identical text.
Complete B successfully, fail A, start C, destroy twice, then complete C.
Only B publishes. The mounted view renders B once. Neither runner reports
A's obsolete error. Repeat with B failing to observe one current error.
Cancel C during registration and expect its eventual cancellation hook once.

## Fixture decisions

- S1 and S5 use the Boolean cycle contract above in place of 10's void command.
- S2 and S3 allow `let chosen: Text? = id` and infer `let chosen = some(id)`.
  A missing context for `none` requires an annotation. Omitted results in
  Approval handlers mean Void. Fallible perform and async search require
  `!Void` even without a payload.
- S2 recovery fixture. In a keyed loop containing a match, delete the match
  terminator. At the enclosing closing tag report the unmatched block and
  show both opening locations. Do not silently move rows into the final arm.
- S4 and S5 use the [review resolutions](review.md) for effect ordering,
  drain and reentry. Registration syntax and selection reconciliation
  still need review.
