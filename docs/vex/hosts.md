# Vex Draft 08 — Modules and Hosts

Provisional design for review. Uses [syntax](syntax.md), [ownership](ownership.md), [reactivity](reactivity.md), [async](async.md), [components](components.md) and the [harness](harness.md). No compiler, runtime or host coverage is claimed. The examples trace capability injection from a headless module to a mounted Neovim panel.

## 08.module — Visible names and dependencies

A `.vex` file is one module. `export` makes a declaration visible to importers. A declaration without `export` is private and can never be named through a path.

Consider a portable `permissions.vex` exporting the `Permissions` class and `Rule` type from [Draft 07](components.md). Keep its decision helper `next` private. A sibling panel imports its public names.

```vex
use ./permissions { Permissions, Rule }
```

Imports form an acyclic graph over module paths (`./`, `../`, package names). Name a missing, private or cyclic declaration and the compiler reports it at the `use` or the reference site, naming the exporting file. Reject duplicate local import names. At the entry point check the transitive set of required host bindings. Report the first unavailable capability with the import chain leading to it. A headless application importing a renderer indirectly must move that dependency to its mounted entry point.

## 08.extern — A typed, validated boundary

An `extern` declares one host capability with an explicit result type. Evaluation, once per callee and argument, belongs to host adapters. Externs may retain their arguments, so validation treats a callback passed to an extern as escaping unless the extern declares a shorter lifetime or a revocation contract.

At the adapter boundary check the binding signature before use and validate incoming data before publication. Apply [Draft 03](functions.md) to legacy pairs. Reject a simultaneous value and error as malformed. Reject malformed event IDs before dispatch. Translate expected host failures into typed errors and preserve invariant traps.

## 08.inject — Concrete injection

The application supplies an adapter operation to a portable function. The following proposed example keeps the subscription live until the panel closes. `PanelPort` represents an application-defined interface to a fake or Neovim adapter. Use the nominal host type `PanelPort` and the trusted member signature
`on_activate(registered run: function(Text) -> Void) -> !Registration`.
The adapter enforces [D4](specification.md#d4--bound-a-retained-callback).

```vex
async function run_panel(client: Permissions, port: PanelPort) -> !Void
  let panel = try port.open("Permissions")
  defer panel.close()

  let registration = try panel.on_activate(function(id: Text)
    let _ = client.cycle(id)
  end)
  defer registration.revoke()

  try await panel.wait_closed()
end
```

The caller owns the client and guarantees it outlives the task. The mounted entry point binds the port to the Neovim renderer of `SessionPanel`. The headless runner injects a fake that emits the same IDs without loading Neovim. Neither port grants arbitrary editor access. A child may receive a narrower capability set. Missing operations cannot be recovered through an ambient host lookup.

Opening failure leaves no handle. Registration failure unwinds the panel. The adapter must undo partial installation on failure. On normal dismissal, failure or cancellation, invalidate delivery immediately and run defers in reverse order under [Draft 06](async.md). The close signal ends the wait. Releasing a dismissed panel is idempotent. A short-lived setup function with the same defers would revoke on return.

## 08.boundary — Rejected boundaries and recovery

```vex
use ./permissions { next }
```

Point to `next` and its private declaration. Suggest calling the exported client operation. For a cycle, show each import edge and suggest extracting common types.

```vex
legacy.listen(function(id: Text) => client.cycle(id))
```

If `listen` may retain the callback indefinitely, report the borrowed `client` at the capture and mark the escaping call. Require a registration contract tying revocation to the borrower lifetime or pass an owned value snapshot. A returned token alone cannot prove this contract.

## 08.revocation — Revocation during dispatch

A registration has identity and a revoked state. Close detaches registrations before dropping captures, and the host detaches a panel's listeners. [Surface:emit](../../environment/config/nvim/lua/surfaces/Surface.lua#L19) currently iterates a live list and [Surface:on](../../environment/config/nvim/lua/surfaces/Surface.lua#L56) returns the surface. In this proposal, the new contract snapshots registration IDs in order, validates registration identity and permission before each handler, and skips revoked or already-removed handlers. A handler that revokes a later handler in the same emission prevents that handler from running.

Order during a queued dispatch: mark revoked, remove the queue entry when possible, then release captures. An already queued token checks revocation before reading captures. A listener revoked mid-emit cannot mutate the snapshot to run again. Reentrant `revoke` is idempotent. A running callback retains its current frame until return. Registrations added during delivery wait for a later emission. Check mount generation and registration identity even if a key is reused.

The adapter owns the guard before exposing a callback to the host.
If installation fails, revoke queued tokens and detach their captures
before returning failure. Confirm drain separately once active frames exit.
A shared unisolated source stays unavailable until safe. Independently
isolated sources may proceed. See [G3](review.md#g3--assign-failed-registration-cleanup-to-the-adapter).
Correlate operation echoes with the originating command as required by
[G4](review.md#g4--preserve-committed-work-under-feedback-limits).

## 08.checks — Paired unrun cases

Both backends, repeated through the Neovim adapter, all **unrun**.

| Case                  | Headless expected                       | Mounted expected                              |
| --------------------- | --------------------------------------- | --------------------------------------------- |
| Import private `next` | Diagnostic with location and suggestion | No panel mounts                               |
| `port.open` fails     | `!Void` error, no handle                | No buffer created                             |
| Malformed host pair   | Boundary rejection                      | Same rejection, no dispatch                   |
| Close panel           | Listeners detached, capture released    | Listener and keymap counts return to baseline |
| Revoke during emit    | Later handler skipped                   | Later keymap/stand-in handler skipped         |
| Queue, revoke, drain  | No capture access, zero retained owners | Zero live handles before GC                   |

Counts for Draft 09: registrations, listeners, keymaps, buffers, retained captures, timers and queued callbacks across repeated mount and unmount.

## Open decisions

Compare an immutable ID snapshot with a versioned list under nested delivery before choosing storage.
