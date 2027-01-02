# Harness design study — One turn, two views

Proposed application of the [syntax study](syntax.md). Examples cover a
small stream vocabulary. The current [session](../../environment/config/nvim/lua/agent_ui/session/Session.lua#L138)
appends to history before notifying listeners. Keep that single publication
point. Give each turn its own lifetime and let both surfaces borrow it.

```vex
enum Update
  text(chunk: Text)
  ask(request: Request)
  finished
  failed(error: Error)
end

enum Phase
  running
  waiting(request: Request)
  finished
  failed(error: Error)
  cancelled
end

class Turn
  state chunks: List<Text> = []
  state phase: Phase = .running

  derive active = match phase
    case .running | .waiting(_) => true
    case .finished | .failed(_) | .cancelled => false
  end

  function receive(update: Update)
    if not active then return end

    match update
      case .text(chunk) => do
        chunks.push(chunk)
      end
      case .ask(request) => do
        phase = .waiting(request)
      end
      case .finished => do
        phase = .finished
      end
      case .failed(err) => do
        phase = .failed(err)
      end
    end
  end
end

component TurnStatus(turn: Turn)
  match turn.phase
    case .running => <Text>Working</Text>
    case .waiting(request) => <Text>{request.title}</Text>
    case .finished => <Text>Done</Text>
    case .failed(err) => <Text>{err.message}</Text>
    case .cancelled => <Text>Stopped</Text>
  end
end

component TurnBody(turn: Turn)
  <Markdown chunks={turn.chunks} />
end
```

`Markdown` is a proposed incremental renderer. Feed it only the appended
suffix on ordinary updates. Rebuild on replay divergence. Store each chunk
once in the canonical history. The list above models the text projection.
Compare its output with a one-shot render before optimizing.

## Keep authority outside the views

The workspace owns sessions. Each session owns its queue, current turn and
durable history. Closing a panel detaches its reads. Closing the session
revokes its registrations and releases the turn. Historical rows retain
values without keeping live clients reachable.

Bind incoming callbacks to the originating turn at dispatch, following
[turn creation](../../environment/config/nvim/lua/agent_ui/session/Session.lua#L484).
Check the registration generation and turn identity before every delivery.
A transport that lacks turn IDs must isolate streams or drain the old stream
before starting another. Relabeling arrivals with the current turn is unsafe.

```vex
enum Command
  answer(turn: Number, request: Text, allow: Bool)
  stop(turn: Number)
  dismiss(item: Text)
end
```

Follow [A1.1](applications.md#a11--separate-a-decision-from-its-effect).
The session commits the decision and effect record together. The runner
claims a committed record once and calls the adapter outside that transaction.
An uncertain send never reopens the request. Logical lease release alone
cannot free an attached transport. Require the [matching drain acknowledgement](review.md#r2--release-admission-only-after-the-adapter-is-safe).

The session validates a command against live state. Consume a pending answer
once before calling the adapter. Recheck authority at execution. A grant is
never created by replay. The example assumes one outstanding ask. A full
adapter needs a collection keyed by request ID for simultaneous asks.
Use stable queue IDs like [PromptQueue](../../environment/config/nvim/lua/agent_ui/session/queue/PromptQueue.lua#L75).

## First replay fixture

1. A starts, emits text and requests permission P. Both views see A.
2. Stop A. Mark it cancelled and revoke P before sending transport cancellation.
   Detach one view. The other still sees the cancelled state.
3. Start B after admission. Deliver A's late approval, chunk and completion.
   Expect no grant, tool execution, history append, or phase change for B.
4. Replay history twice. Compare rows, status and command counts. Replay
   never executes an effect. Destroy twice and drain pending callbacks.
   Live registrations and leases must return to baseline.

## Queue, admission and capability narrowing

Admission is a pure predicate: `Admission:allows` counts running sessions and
endpoint-pool occupancy, always admitting an already-running session
(`environment/config/nvim/lua/agent_ui/session/gates/Admission.lua#L102-L108`),
and `release()` re-checks each waiting session before draining (`#L124-L135`).
`submit` queues when admission refuses (`Session.lua#L615-L637`). Keep that
shape; `SubmitResult` becomes a typed enum (`Started`, `Queued`, `Steered`,
`Rejected(why)`) instead of an error pair. A steer arriving after `Stop` is
`Rejected`.

Narrowing is monotonic. `session_policy.build` intersects the parent's tool
allow-list with the request and clips the permission ceiling
(`environment/config/nvim/lua/agent_ui/session/policy.lua#L15-L54`); a child
never widens either. `SessionHub:_open` refuses native-only delegation options
on other agents and enforces max depth
(`environment/config/nvim/lua/agent_ui/session/SessionHub.lua#L230-L235`). In
Vex there is one constructor: the capability value records
`(read_only, allow_exec, ceiling, tools)`, and `narrow(parent, request)` is the
only way to build one. Revocation precedes cleanup, and a revoked grant is
removed before pending asks are cancelled (drafts 04 and 06 boundary).

## Fleet and host adapters

`orchestrator` is the fleet surface: `start_worker` builds session options
(`environment/config/nvim/lua/agent_ui/fleet/orchestrator.lua#L163-L181`),
`start_map` fans out per item (`#L201-L223`), `wait_sessions` reports settled,
running and waiting-on-user (`#L374-L423`), and `close_settled` sorts by depth
so children close before parents (`#L352-L372`). Model that as a `Fleet` owning
child keys and a `settle` function; host adapters (`fleet/tools.lua`,
`agents/builtins.lua`) only marshal schema-validated arguments and results.

Adapters are extern functions. An ACP connection, a native provider and a
status line each supply a narrow interface; `Session:can(name)` reads the
connection's advertised capabilities (`Session.lua#L210-L214`) and must return
`false` on a missing or revoked capability rather than error. The host surface
is injected so application behavior stays testable headlessly, per the agent
guide.

## Phased replay parity

Replay is a shadow log: `History:begin_replay` starts a shadow, `append`
withholds events while replaying, and `end_replay` adopts only what is new or
reports divergence
(`environment/config/nvim/lua/agent_ui/session/history/History.lua#L136-L145`,
`#L318`; cases in `History_spec.lua#L38-L173`). Phase the port:

1. **Parity first.** The Vex session mirrors the Lua log shape and emits
   identical adopted/appended/reset notices for existing fixtures.
2. **Second backend.** The readable-Lua emitter passes the same fixtures;
   reject agreement between two backends that share lowering.
3. **Host.** Status and transcript parity headlessly, then the editor
   adapter. No timing claims before a measured run.

Unresolved: exact `Event` field spellings, whether `Status` is memoized or
derived per frame, and draft 06's rules for a completion arriving after
suspension.
