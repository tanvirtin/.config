# Draft 04 — Ownership and lifetimes

Provisional design for review. Uses [draft 01](values.md),
[draft 02](types.md), [draft 03](functions.md) and [syntax](syntax.md).
No compiler or runtime coverage is claimed. Callback syntax depends on drafts
03 and 06; disposal ordering depends on draft 05.

## 04.owner — Own, borrow, revoke

Value data copies. A class instance has reference identity, and one owning
instance or binding releases it. Construction makes the enclosing declaration
the owner; `defer instance.destroy()` records explicit release. Parameters,
props and stored struct copies borrow. Borrowers call the owner's methods but
never destroy it. Two panels therefore take the same `Permissions`; closing
either panel leaves the other and the client working:

```vex
class Panel(rules: Permissions)
  function pick(id: Text) -> Bool
    rules.cycle(id)
  end
end

function run() -> Void
  let permissions = Permissions([
    Rule { id: "a", decision: .deny },
    Rule { id: "b", decision: .allow },
  ])
  defer permissions.destroy()
  let first = Panel(permissions)
  defer first.destroy()
  let second = Panel(permissions)
  defer second.destroy()
  let _ = first.pick("b")
  let _ = second.pick("b")
end
```

Each local owns its panel. The panel borrows `Permissions` through its constructor. Its
destroy revokes its subscriptions; it does not close `permissions`. Deferred
calls run in reverse order, so both panels detach before their client is
released. Callback handles have identity and a revoked state; revoking removes
the registration once.

## 04.construct — Fail before an owner exists

Construction owns each child immediately; registration records acquisition
one at a time. A partial failure releases only successful acquisitions in
reverse order exactly once and preserves the original error.

1. Acquire a file. If opening fails, release nothing.
2. Register file cleanup. Construct a panel borrowing the shared client.
   On failure release acquired children in reverse order, then close the file.
3. Register panel cleanup. If subscription fails, revoke any partial
   registration, destroy the panel and close the file. Preserve the first
   error even if another release fails. Continue all remaining cleanup.
4. On success use the panel inside this scope. Revoke, destroy and close
   on exit. Returning a panel with deferred destruction would return a dead
   object. Reject that return. Only a fresh result can transfer under [D5](specification.md#d5--construction-and-transfer).

## 04.diagnostic — What the checker proves

Static checks prove owner identity, no write through a borrow, and no borrow
escaping its owner through return, stored field, queued callback or unknown
extern. A retained host callback uses [registered](specification.md#d4--bound-a-retained-callback).
A pending flag or captured snapshot does not prove the owner exists.

```vex
function escape_callback(rules: Permissions) -> function(Text) -> Bool
  return function(id: Text) -> Bool
    rules.cycle(id)
  end
end

function borrow_invalid() -> function(Text) -> Bool
  let permissions = Permissions([])
  defer permissions.destroy()
  return escape_callback(permissions)
end
```

The checker rejects `escape_callback(permissions)` at the return: the
closure captures borrowed `rules`, which escapes the owner's lifetime. Pass
a value, or explicitly own the client at a longer-lived boundary. The host
cannot prove it dropped a callback; revocation rejects queued invocation,
and the host releases queued activations, timers and subscriptions before
destroying captures.

## 04.timer — Revocation reaches queued work

The [panel timer](../../editor/hosts/nvim/host.vex#L191) closes a libuv timer
then schedules another closure. Closing the timer does not remove that
queued closure. Revocation precedes cleanup: mark the registration revoked,
remove its host queue entry when possible, and require an already queued
invocation to check revocation before accessing captures. Dropping the timer
handle alone leaves the queued closure reachable. Draft 06 owns draining.

## 04.teardown — Order and proof

Destroying twice is a no-op after the first completion. Teardown marks the
instance destroying and ignores reentrant destroy, revokes callbacks, releases
host registrations and owned children in reverse construction order, then
releases the instance. Borrowed clients are not destroyed. Draft 05 owns
subscription disposal; draft 06 owns cancellation draining.

Both backends must pass: two panels close independently; partial construction
cleans once; queue, revoke, destroy, drain leaves no access or retained owner;
destroy releases one handle, twice releases nothing; failure preserves the
original error and cleanup order.
