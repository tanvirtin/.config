# Draft 03 — Functions, closures and errors

Use the [redesign syntax](syntax.md). The rules below are proposals.
The [current compiler](language.md#errors) still expects error pairs.

## 03.lookup — A successful miss

```vex
function find_rule(path: Text, id: Text) -> !Rule?
  let file = try open(path)
  defer file.close()

  for rule in try read_rules(file) do
    if rule.id == id then return rule end
  end
  return none
end

function decision(path: Text, id: Text) -> !Decision
  let found = try find_rule(path, id)
  match found
    case some(Rule { decision, .. }) => decision
    case none => .ask
  end
end
```

An unreadable permissions file must never silently become an empty policy.
The caller can recover locally while preserving a successful miss.

```vex
let found = find_rule(path, id) catch err do
  report(err)
  return
end
```

Here the enclosing function returns `Void`. The handler exits that function.
A handler that continues must produce the success type, here `Rule?`.

| Signature   | Normal return               | Failure    |
| ----------- | --------------------------- | ---------- |
| `-> Rule`   | One rule                    | Disallowed |
| `-> Rule?`  | A rule or `none`            | Disallowed |
| `-> !Rule`  | One rule                    | `fail err` |
| `-> !Rule?` | A rule or `none`            | `fail err` |
| `-> !Void`  | Bare return or fall through | `fail err` |

The outer `!` applies to the entire successful result. It belongs to a
function signature, including a callback such as `function(Text) -> !Rule?`.
An omitted result means `Void`. Named functions declare parameter types.
Evaluate the callee and arguments once, left to right. Every reachable
value-returning path must return explicitly or finish in a value expression.

- `fail err` requires an `Error` and exits the nearest fallible function.
  It cannot jump through a closure boundary. A nonfallible closure must
  handle its own errors.
- `try` consumes one fallible call and propagates failure unchanged.
  `catch` consumes that same call locally. Reject combining both on one call.
  An ignored result still requires handling the failure.
- `??` handles absence. Write `(try find_rule(path, id)) ?? default_rule`.
  Evaluate the fallback only on a successful miss.

The existing pair convention keeps the error slot visible even on success.
It also requires special narrowing for `none, err`. Prefer `!T` over a
new `throws` clause here because it keeps callback types compact. Follow [D2](specification.md#d2--signatures-and-error-boundaries) for callback results.
An explicit result enum remains useful for storing outcomes in a list.

## 03.capture — How long can a closure live?

```vex
let selected = rules.filter(function(rule) => rule.id == id)

let on_activate = function(rule: Rule)
  let _ = permissions.cycle(rule.id)
end
```

An expression closure returns the expression. Infer omitted parameter types
only from a known callback signature. The block form supports statements
and early exits. No implicit conversion of an arbitrary expression to a
callback. A template event binding defers evaluation until delivery under [S5](specification.md#s5--publication-events-and-tasks).

Capture fixed data by value. Each loop iteration supplies its own binding.
Allow synchronous closures to update a local `var` only when the callee
proves the callback cannot escape. Reject a mutable local capture when
the callback can be queued, stored or returned. An unknown extern may
retain its arguments. Make an immutable snapshot or move live state to
an explicit owner. A snapshot containing a class still borrows that class.

The block above borrows `permissions`. Invoking it immediately is safe.
Returning it to an unbounded host queue would let the host call a destroyed
client. Reject that escape unless the registration has a proven shorter
lifetime or revocation contract.

The [panel timer](../../editor/hosts/nvim/host.vex#L191) closes a timer
and schedules another closure that checks the unmounted flag. Closing the
timer alone leaves the queued closure reachable. Draft 04 must specify
who owns registration, how revocation releases captures and how to reject
an invocation already queued. Draft 06 owns cancellation ordering.

## 03.exit — Cleanup and host boundaries

Register a deferred call after evaluating its arguments. Run registered
calls once in reverse order on each scope exit, including early return,
propagation, loop exit and cancellation. Evaluate the return value before
cleanup. Require synchronous infallible cleanup in this first proposal.
If closing can fail, handle it in a helper or explicitly before returning.
Retain the current cancellation-only cleanup use cases for draft 06.

The [buffer deletion extern](../../editor/hosts/nvim/api.vex#L110) has
no declared failure result. Its [caller](../../editor/hosts/nvim/host.vex#L182)
currently catches a host exception. During migration a host adapter must
translate expected deletion failures to `!Void` and decide explicitly which
ones are safe to ignore. A bounds trap or violated invariant must remain
visible. Replacing every old `try ... catch` mechanically would change behavior.

At the existing pair boundary, decode `value, none` as success and
`none, err` as failure. Permit `none, none` only for optional or void
success. Reject a simultaneous value and error as a malformed host response.
Keep host exceptions separate until a typed adapter translates them.

## Checks for both backends

| Case                                      | Required result or diagnostic                                                 |
| ----------------------------------------- | ----------------------------------------------------------------------------- |
| Open fails                                | Propagate the same error. Zero reads and closes.                              |
| Read fails after open                     | Close once. Never evaluate the missing-rule fallback.                         |
| Match or exhausted input                  | Close once. Return the matched decision or ask respectively.                  |
| Two deferred calls and early failure      | Run the second then the first. Preserve the error.                            |
| Bare `find_rule(path, id)`                | Point at the call and suggest propagation or local handling.                  |
| `try` in a nonfallible function           | Point at `try` and the enclosing signature. Suggest `catch`.                  |
| Untyped closure parameter without context | Point at the parameter and request an annotation.                             |
| Escaping mutable capture                  | Identify the captured binding and the escape site.                            |
| Queue activation, revoke, destroy, drain  | No access to the destroyed owner. No retained registration or captured owner. |

These cases await compiler fixtures. The [ledger](ledger.md#design-sequence)
tracks the dependency on draft 04.
