# Draft 00 — Memory and lifetime guarantees

**Agreed direction for Neovim on LuaJIT.** Use value semantics, ownership
and escape analysis. Allow multiple components to observe a client and call
its public commands. Defer general exclusive mutable borrowing until a real
case requires it. The detailed checks below are proposals for review.

## 00.share — Two panels, one client

```vex
function run(initial: List<Rule>)
  let rules = Permissions(initial)
  defer rules.destroy()

  let first = Panel(rules)
  defer first.destroy()
  let second = Panel(rules)
  defer second.destroy()

  let before = rules.rules
  first.pick("b")
  second.pick("b")
end
```

Both panels borrow the same client. The second command sees the first
command's committed change. The snapshot retains the original decisions.
On return, release the second panel, then the first, then the client.
Moving the client's deferred release below the panel declarations would
reverse that dependency. Diagnose the conflicting cleanup order even if
there are no further explicit reads.

## 00.copy — What assignment preserves

| Operation                                   | Observable result                                                                                                    |
| ------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| Copy a struct, enum, list or map            | A later nested write leaves the original data unchanged.                                                             |
| Copy a class reference                      | The new binding borrows the same object. It gains no destruction authority.                                          |
| Copy a record containing a class            | Data fields are independent. The class field still borrows its original owner.                                       |
| Construct a child in a class field          | The containing instance owns and releases the child.                                                                 |
| Receive a class through a parameter or prop | Call public methods and observe state within the borrow lifetime. Direct state writes and destruction are forbidden. |

Separate the two compiler tasks. A lifetime check prevents an invalid use
of a client. Value lowering must preserve snapshots even in a program with
no clients. Start with a simple copying reference for [VEX-004](issues.md#vex-004--mutable-local-can-change-immutable-parameter).
Optimize storage reuse only after proving no observable alias can see the write.

## 00.escape — What the checker should establish

Use one control-flow analysis before both emitters. Follow references through
fields, callback captures and deferred calls. Include early exits, failure
and cancellation. Preserve source spans for creation, escape and later use.

1. Construction creates an owner. Require a release on every exit through
   explicit cleanup or an enclosing owner. Keep local cleanup visible with
   `defer` for the initial experiment.
2. Assignment never implicitly transfers ownership. Reject returning a
   borrowed local or an object scheduled for destruction. Allow direct fresh constructor returns under
   [D5](specification.md#d5--construction-and-transfer).
3. Allow a synchronous callback to borrow a live client. Reject an escape to
   an unknown retaining host. A framework registration may retain a borrow
   only if its lifetime and revocation contract cover every delivery path.
4. At a branch join, reject a read reachable after destruction. Accept the
   same read when the destroyed branch returns before the join. A repeated
   owner destroy remains harmless. Ordinary use after destruction is invalid.

See the [source audit](borrow-audit.md) for contrasting implementations and
paired fixtures. Avoid requiring whole-client exclusive access for a command.
The [transaction rules](reactivity.md) govern when observers see writes.

## 00.release — What must happen at runtime

The [owner](ownership.md) marks itself unavailable before cleanup can
reenter. Revoke registrations, detach captures and cancel pending work.
Release acquired resources once in reverse dependency order. Never destroy
borrowed collaborators. If construction fails, unwind only acquired resources.

Check identity and liveness again when [async work](async.md) resumes.
A queued callback must be safe to drain after unmount. A closed view must
also become collectible even if its former client remains live. Removing
the visual row alone establishes neither property.

LuaJIT decides when unreachable storage is reclaimed. No finalizer is
required for correctness. No allocation count, collection deadline or native
memory layout is promised. A future target must preserve observable copy,
command and cleanup behavior.

## First verification pass

Run the paired cases on readable Lua and bytecode. For the mounted case,
open two Neovim panels, close one, update the client and observe exactly one
remaining subscriber. Queue another activation, destroy the owner twice
and drain callbacks. Require zero late writes and baseline live timer,
subscription and host handle counts before forcing GC. Then release test
references and check collectability separately. These tests are pending.
