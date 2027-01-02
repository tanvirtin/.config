# Vex proposed specification

Stage 2 review candidate for Neovim on LuaJIT. The [ledger](ledger.md#resume-here)
records approval of the sequence and the direction of [study A](syntax.md).
The [review gates](#review-gates) settle the initial fixture contracts. Use this
document to write the Stage 3 examples. Preserve the original drafts as
design history. [Language](language.md) and [grammar](grammar.md) describe
the shipped compiler. The examples and diagnostics below are uncompiled.

## S1 — Read and change a value

```vex
enum Decision
  allow
  ask
  deny
end

struct Rule
  id: Text
  decision: Decision
end

function next(d: Decision) -> Decision
  match d
    case .allow => .ask
    case .ask => .deny
    case .deny => .allow
  end
end

class Permissions(initial: List<Rule>)
  state rules = initial
  derive allow_count = rules.filter(function(r) => r.decision == .allow).len

  function cycle(id: Text) -> Bool
    for i, rule in rules do
      if rule.id == id then
        rules[i].decision = next(rule.decision)
        return true
      end
    end
    return false
  end
end
```

Validate unique IDs when ingesting rules. [Values](values.md) and
[reactivity](reactivity.md) expose a missing ID as false. The void command
in [components](components.md) and [idioms](idioms.md) loses that information.
Keep the Boolean result for callers that need it. An event may ignore a
successful ordinary result. It must still handle failure.

## S2 — Forms and inference

| Earlier alternatives                     | Recommended spelling and reason                                                                                                                                                                             | Error location and recovery                                                                                                   |
| ---------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| 01–02 brace bodies or study A blocks     | Close declarations, functions, branches, matches and loops with `end`. Use braces for named construction, field patterns, maps and template interpolation. This distinguishes data from control flow.       | At a block-opening brace suggest the matching header and `end`. For a missing terminator point back to the opening construct. |
| Mutable local `let` or explicit writes   | Local `let` fixes a binding, `var` permits writes, module `const` fixes a module value. A nested write counts as a write.                                                                                   | At the assignment name the immutable root. For a working copy suggest `var`. For a shared edit call the owner.                |
| Explicit results everywhere or inference | Annotate each named function parameter and declare non-void results with `-> T`. Omission means `Void`. Infer initialized locals, state and derives when unambiguous. Context may type a closure parameter. | At `let rows = []` request an element type. At an unconstrained `function(x) => x` request a parameter type.                        |
| 01 braced derive or 07 expression        | `derive name = expr` optionally annotates the name. A multi-step expression uses `do ... end`. A match consumes its own `end`. This preserves one expression rule.                                          | At `derive n = {` suggest `do` and a final value. Reject effects at the offending call.                                       |
| 01 brace loop or 07 keyed template       | Use `for i, item in items do ... end` or omit the index. A repeated template takes `key expr` before `do` for persistent identity.                                                                          | At a missing key for stateful rows suggest a stable ID. Reject duplicate sibling keys before changing the view.               |
| 02 optional context or explicit wrapping | Accept `some(x)` as construction and pattern. Lift a required value only at a known optional destination as in 03's `return rule`.                                                                          | Reject nested optionals at the second suffix. Use a payload enum for a distinct cleared value.                                |
| Bare async action or explicit policy     | Use `async function` for ordinary tasks and `async(latest) function` for replacement. Never infer replacement from the method name.                                                                                     | Flag unknown policies on the modifier. Require an explicit choice if latest-only publication is promised.                     |

Use dot access, dense zero-based lists and named record fields. A single
expression closure uses `function(x) => expr`. A block closure uses `function(x: T) ... end`.
The final expression supplies a result. Use `return` for early success.
Write `if condition then ... elseif condition then ... else ... end`.
Conditions require Bool. A template uses paired or self-closing tags and
`{expr}` for evaluated content. No implicit table shape or truthiness.

## S3 — Values, patterns and failures

[Memory](memory.md) and [values](values.md) define snapshot behavior.
Assignment and argument passing preserve independent observations of records,
enums and collections, including nested values. Sharing storage is legal only
when indistinguishable from a copy. Class values preserve identity. An immutable
binding can invoke an authorized command. Only the owner writes its state.
During migration classify local writes and review alias-dependent changes.
The existing audit cannot prove snapshot safety.

Use [collection contracts](types.md). List `get(i)` yields absence for an
invalid index. Bracket access requires an in-range integer, with a diagnostic
for a known bad literal and a checked trap otherwise. Assignment replaces an
existing slot. Map reads yield optionals. A map write inserts or replaces.
Extract, change and write back an optional record. Reject NaN keys and
optional collection elements or map values. Use a list for ordered output.

Evaluate a match subject once. Try arms in order. A guard contributes no
guaranteed coverage. A bare name binds, `_` discards, `.variant` selects
a case and payload arity must match. Alternatives bind the same names and
types. A record pattern lists every field or ends with `..`. Reject missing
variants at the match and suggest the uncovered arm. Wrap multi-step arms
in `=> do ... end`.

```vex
function decide(path: Text, id: Text) -> !Decision
  let found = try find_rule(path, id)
  match found
    case some(Rule { decision, .. }) => decision
    case none => .ask
  end
end
```

Here [find_rule](functions.md) returns `!Rule?`. Failure propagates before
matching. An empty result alone selects ask. `fail err` originates failure.
Require `try` in a fallible caller or `catch err do ... end` at the call.
A continuing handler produces the success type. Require parentheses in
`(try find_rule(path, id)) ?? fallback`. Evaluate the fallback only for
absence. False, zero and empty text are present. Bounds traps stay visible.

## S4 — Ownership, cleanup and host boundaries

Apply [ownership](ownership.md) to every acquisition, including partial
construction. Keep one responsible owner per resource. A borrower may
invoke public operations while live. Borrowing never grants destruction.
Ordinary closures can retain value snapshots. Reject an escaping mutable
local or unbounded borrowed capture at both the capture and escape site.

- **Suspension.** The borrowed client in [run_panel](hosts.md) is valid
  only if its owner outlives the task and all uses are bounded. A queued
  host callback also needs a revocable registration. `defer` alone proves
  neither fact. Point at the capture, suspension and missing contract.
  Suggest joining the task before teardown or passing an owned snapshot.
- **Acquisition.** Register cleanup immediately after success. A failed
  second mount releases the first. The adapter unwinds resources it acquired
  before reporting failure. Evaluate deferred arguments once at registration
  and run synchronous infallible calls in reverse order on every exit.
- **Unexpected cleanup faults.** [03](functions.md) excludes a fallible
  deferred call. [09](runtime.md) injects host faults to test robustness.
  Reject a known fallible defer and request a wrapper with explicit handling.
  If the host violates its contract, attempt remaining releases once, preserve
  the primary failure and report cleanup faults separately. A failed release
  remains visible in resource counters.
- **Destruction.** Mark destroying before any user cleanup. Revoke delivery,
  detach subscriptions and request cancellation before releasing owned
  resources in reverse order. Ignore repeated or reentrant destroy. Drain
  outstanding host work without re-entering application code. Active frames
  keep their captures through return. Detach queued captures on revocation.

Keep modules private by default. Only exported names cross import boundaries.
Diagnose cycles with the import chain. Require explicit capabilities for
transitive host dependencies. A headless entry point must work without a
renderer. Inject the Neovim adapter only at the mounted entry point.
Validate extern signatures, values and callback contracts. Decode the legacy
value/error pair once at the adapter. Reject concurrent value and error or a
missing required result before publication. An unknown extern may retain inputs.

## S5 — Publication, events and tasks

```vex
component SessionPanel(client: Permissions, filter: Text)
  state choice: Text? = none
  derive selected = present_id(client.rules, choice)
  derive visible = rules_matching(client.rules, filter)

  function activate(id: Text)
    if client.cycle(id) then choice = some(id) end
  end

  <Col>
    for rule in visible key rule.id do
      <SessionRow rule={rule}
        selected={selected == some(rule.id)}
        on:activate={activate(rule.id)} />
    end
  </Col>
end
```

Assume application helpers and row components from [07](components.md).
**G1.** A key promises continuity within its list. Use a source-assigned
ID stable across edits and never recycled within a client lifetime. A display
label or reusable database key alone is insufficient. When identity can be
reused, the source supplies a fresh incarnation as part of the ID. A wholesale
refresh lacking evidence of continuity assigns new IDs. Equal IDs in adjacent
committed snapshots mean the same entity, regardless of intermediate writes.
A real replacement must change the ID even within one commit. Reject duplicate
live IDs before commit. No pointer comparison or mutation log is required.

The panel remembers at most one ID. Its pure derive checks source membership
before publication. Removing that ID clears observable selection atomically
without a render write. A retained obsolete ID cannot match again. Reset choice
on client replacement. Rollback preserves the old choice and live registrations.
An event attribute defers its expression to delivery. Capture the ID by
value and borrow the client. Scope keys to one mounted list. Reordering
preserves focus and row state. Removal releases row state and invalidates
its generation. If the focused row leaves, return focus to its panel.
Revealing a filtered row restores its selection without taking focus.
Revoke handlers on client replacement. Validate mount generation and
registration identity before resolving the current row. Never dispatch by
key alone.

1. Snapshot registration IDs in delivery order. Check authority, mount,
   generation and registration before touching captures. If A revokes B,
   skip B even if a new B appears with the same key. New handlers wait for
   another dispatch. A stale click never calls `cycle`.
2. One synchronous event or outer command opens one transaction. Nested
   commands join it. Derives see staged writes. Reject dependency cycles
   and validate invariants before publishing data and dependency edges
   together. Notify once per changed instance. Observer writes run later.
   Failure preserves prior values and subscriptions. External effects cannot
   be rolled back.
3. Each suspension commits the current successful segment. Resume in a
   fresh transaction. Under [latest](async.md) retire the previous invocation
   before requesting cancellation. Check owner, generation and task identity
   at resume and immediately before publication. Obsolete success and failure
   perform cleanup without notifying the current view.
4. Register a task before invoking its starter. Exactly one terminal outcome
   wins. If cancellation wins before the hook arrives, invoke the returned
   hook once. A synchronous success consumes no cancellation hook. Keep
   unconditional release independent of cancellation.

### S5.1 — Commit and delivery boundaries

A transaction runner may stage an effect as data with state. Publish both
or neither. Keep records private to the runner. Derives and observers
cannot inspect the effect queue. No adapter sees a staged effect. The runner
claims each committed effect at most once outside the transaction and
checks authority at execution. An ambiguous host outcome never restores a
consumed grant. See the [worked decision](applications.md#a11--separate-a-decision-from-its-effect).

A cycle in the derive graph aborts one transaction before publication.
Observer feedback spans separate committed transactions. Limit that feedback
without undoing committed snapshots. One scheduler serializes delivery across
a connected graph. Observer writes
queue behind the whole batch. A tick may yield without resetting the input's
cascade counter. Check liveness before each starter as well as on resume.
A failed starter revokes queued delivery even without a cancellation hook.
Keep transport capacity reserved through acknowledged drain. The [R2 and R3
schedules](review.md) define late acknowledgements and feedback limits.

**G2.** Authority checks and claim form one serialized operation. Revocation
before claim suppresses delivery. Enter the adapter without yielding after
claim. Reentry at adapter entry cannot undo an attempt. Stop bars publication
by older frames even if cancellation fails.

**G3.** The adapter owns failed registration cleanup before returning failure.
Queued tokens must already be inert. A release request and a matching drain
acknowledgement are both necessary to reuse an attached slot. Quarantine
only the affected slot unless other slots share its unisolated transport.

**G4.** Correlated host echoes inherit the originating budget across ticks.
Admit independent events separately. A cascade limit rejects further
observer commands for its origin. It never discards a committed effect or
blocks mandatory cleanup. Apply the [combined schedule](review.md#g4--preserve-committed-work-under-feedback-limits).

## S6 — Stage 3 acceptance cases

Run these as written traces during application design. Later, compare readable
Lua and bytecode using headless fixtures and mounted Neovim. All are unrun.

| Case                         | Stimulus                                                                    | Required observation                                                                                                        |
| ---------------------------- | --------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| Snapshot                     | Hide A, activate allowed B at visible index zero                            | A unchanged, B becomes ask, count falls from one to zero once, retained snapshot still shows allow                          |
| Miss                         | Call cycle for a removed ID, then deliver a revoked click                   | Direct call returns false with no write. The click never enters a handler.                                                  |
| Shared client                | Mount two panels, close one twice during a client request                   | Its registrations disappear. Only the survivor observes a current success. Destroy the client after both borrowers release. |
| Replacement                  | Start A then B, finish B then fail A, start C and destroy before C finishes | Only B publishes. Every invocation releases its resources once.                                                             |
| [Harness replay](harness.md) | Two views answer the same request, then a chunk arrives after stop          | Consume authority before calling the adapter. One answer reaches it. No stale chunk is published.                           |
| Runtime                      | Queue, revoke, destroy twice and drain                                      | No stale capture reads. Live handles return to baseline before GC. Check weak references independently.                     |

Use [10](idioms.md)'s `PanelHost` as fixture vocabulary. A fixture closes
a mount. A class owner destroys its instance. A registration owner revokes
delivery. An adapter releases its own handles. These operations have
different scopes even when one triggers another. Follow [09](runtime.md)
for timing and retention evidence. No performance or leak claim follows
from this design.

## Review gates

**Stage 3 design decisions.** These rules supersede conflicting examples
in drafts 00–10. They define Stage 4 fixtures. No compiler coverage is
claimed. See the [verification plan](observability.md).

### D1 — Inference flows from the destination

Infer an initializer from its own expression and its declared destination,
including a parameter, return slot or collection element. Never infer from
later assignments. Lift T to T? once at a known optional destination.
`some(x)` explicitly constructs T? from T. In a pattern it unwraps one
present payload. Reject nesting in both directions.

| Accept                          | Reject                             | Expected diagnostic and recovery                                                     |
| ------------------------------- | ---------------------------------- | ------------------------------------------------------------------------------------ |
| `let a: Text? = none`           | `let a = none`                     | At none request the payload type.                                                    |
| `let b = some(false)`           | `let b = some(none)`               | At none reject an absent payload. Annotate the destination and use none directly.    |
| `let c: Text? = "B"`            | `let c = some(a)` where a is Text? | At a reject nested absence. Use a directly.                                          |
| `state phase: Phase = .running` | `state phase = .running`           | At the variant request the enum type. Never guess by searching visible declarations. |

False is present. Verify a fallback with a counter runs exactly once for
absence and zero times for false or propagated failure.

### D2 — Signatures and error boundaries

Named parameters require types. Omission of the result on a named function
or block closure means Void, including async functions. Explicit `-> Void`
is equivalent. Expression closures infer their result. Declare fallibility
explicitly on named functions and block closures. A contextually typed
expression closure may forward a matching fallible result only to a fallible
callback slot. No conversion erases failure. An event handler may discard
ordinary results. Use `let _ =` for explicit discard in other Void bodies.

```vex
function clear(panel: Panel)
  panel.reset()
end

async function refresh(client: Client) -> !Void
  try await client.reload()
end

async function choose(client: Client) -> !Rule?
  let found = try await client.lookup()
  found
end
```

Assume reset returns Void, reload is async and fallible with Void success
and lookup is async with a fallible optional result. Await once to expose
the declared result. Handle its failure at that call. Async does not imply
fallibility. Omitted success payloads never imply optional absence.

| Change                                                                | Reject at                     | Recovery                                                |
| --------------------------------------------------------------------- | ----------------------------- | ------------------------------------------------------- |
| Remove `-> !Void` from refresh                                        | `try` and enclosing signature | Restore the annotation or handle failure locally.       |
| Remove `try` from refresh                                             | Unhandled fallible await      | Propagate or catch. Assigning to a discard still fails. |
| Replace lookup with a synchronous call under await                    | `await`                       | Remove await and handle the synchronous result.         |
| Return a value from clear                                             | Value expression              | Declare the result or explicitly discard the value.     |
| Give a Void callback slot `function(id) => client.cycle(id)` returning Bool | Closure result                | Use a block with `let _ = client.cycle(id)`.            |

### D3 — Recover at structural boundaries

```vex
<Col>
  for row in rows key row.id do
    match row.decision
      case .allow => <Allowed />
      case _ => <Other />
    end
  end
</Col>
```

Track each opener, span and permitted boundaries. An explicit end closes
the innermost eligible block. A closing tag cannot close a language block.
Deleting either adjacent end above produces the same token stream. Report
one missing end at the closing tag, label the still-open loop and show the
nested match location. Suggest inserting one end before the tag. Never
guess which end the author meant to delete or use indentation as grammar.

At a boundary valid only for an ancestor, synthesize missing terminators
for intervening frames, leave the boundary for its owner and mark the tree
recovered. At EOF report remaining openers. A stray end gets one diagnostic
and is consumed. Each recovery step consumes input or pops a frame. Bound
nesting and diagnostic count. Preserve subsequent declarations for editor
queries. Never emit or overwrite a bundle from a recovered tree. Check the
repaired example round-trips and a following function still parses.

### D4 — Bound a retained callback

Class parameters and props borrow by default. A synchronous nonescaping
call needs no lifetime syntax. Use the contextual modifier `registered`
only on a callback parameter of a trusted host declaration. Its lifetime
is tied to the one Registration returned on success. For the first slice
allow one such parameter per operation and require an infallible synchronous
callback. Unknown host declarations may retain arguments indefinitely.

```vex
extern function subscribe(id: Number, registered deliver: function(Update) -> Void) -> !Registration
```

The adapter must bind this declaration to a reviewed implementation of
[G3](review.md#g3--assign-failed-registration-cleanup-to-the-adapter).
A return type alone proves nothing. Reject a missing binding contract at
the declaration. On success the caller must bind the handle and immediately
arm its defer before suspension, failure or escape. At every await prove
the owner outlives the task, the registration cannot escape, and reverse
cleanup revokes before releasing captures. A caller passing a borrow to an
async task must await it in scope or use an owner that joins it on teardown.
Reject an unbounded task at its launch with the captured binding and owner
exit as related spans. Cancellation requests alone do not establish a join.

```vex
async function observe(turn: Turn, port: Transport) -> !Void
  let handle = try port.subscribe(turn.id, function(update) => turn.receive(update))
  defer handle.revoke()
  try await port.drive(turn.id)
end
```

Remove the defer and expect an outstanding registration diagnostic at
await. Remove registered and expect an escaping borrow at the closure.
Queue during installation then fail. Expect zero capture reads and zero
caller revokes. Cancel after installation and expect one effective revoke
before owner release, even if a delayed token is delivered twice.

### D5 — Construction and transfer

The constructing scope owns every successful acquisition until publication
of a complete result. For the first slice allow a fresh class or resource
result to transfer directly to one receiving owner on normal return. Its
type names the resource. No general move syntax or implicit transfer of
arguments. Copies of existing class references remain borrows. Reject a
returned parameter, an already-deferred owner or a fresh result with a
borrow that can expire before the recipient. Point to the return and the
borrow or scheduled destruction. Construct directly in the receiving scope
when the lifetime proof fails.

```vex
function make_panel() -> Panel
  return Panel()
end

function use_panel()
  let panel = make_panel()
  defer panel.destroy()
end
```

For a fallible constructor acquiring A then B, fail before A, between A
and B and after B before publication. Expect release sequences empty,
A and B then A respectively. Success transfers both owned children with
the completed object. The caller destroys once. Preserve the first error
and report cleanup faults separately. An adapter that fails before returning
a handle unwinds its own partial acquisitions. Test fail-after-enqueue using
the same guard as D4.

S5 follows the [G1–G4 schedules](review.md#second-independent-review).
The first implementation target is isolated syntax and recovery fixtures.
All execution, migration and performance claims require separate evidence.
