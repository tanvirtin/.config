# Vex design draft 01 — Values and changes

Proposed semantics for the [language reset](roadmap.md#pre-m6-language-reset).
The examples use target syntax. The [current language](language.md) still
allows aliases to mutate the caller's data in some cases.

## What changes when I edit this?

Read the left side of the assignment. A write changes the value rooted at
that binding. Extracting a value into a local gives it an independent history.
Sharing a live object requires a class reference.

```vex
struct Rule {
  id: Text
  decision: Decision
}

enum Decision { allow, ask, deny }

function next(d: Decision) -> Decision {
  match d {
    .allow => .ask,
    .ask => .deny,
    .deny => .allow,
  }
}

class Permissions(initial: List<Rule>) {
  state rules: List<Rule> = initial

  derive allow_count: Number = {
    var count = 0
    for rule in rules {
      if rule.decision == .allow { count += 1 }
    }
    count
  }

  function cycle(id: Text) -> Bool {
    for i, rule in rules {
      if rule.id == id {
        rules[i].decision = next(rule.decision)
        return true
      }
    }
    return false
  }
}
```

The input contract requires unique rule IDs. Validate them at ingestion.
A removed row returns `false` without a write. The lookup runs synchronously
against current state, so a reorder between render and activation is safe.

The [existing panel](../../editor/plugins/permissions.vex#L79) passes a
filtered index to the unfiltered list. Instead, capture the same stable value
used to reconcile the row. The component borrows `permissions` through props.

```vex
for rule in visible key rule.id {
  <Row on:activate={permissions.cycle(rule.id)}>
    <Text>{rule.id}</Text>
  </Row>
}
```

The row key identifies data within a list. It never looks up a class instance.
The event handler discards the command result. A headless caller can check it.

## Bindings

| Form                       | Meaning                             | Who can write?                            |
| -------------------------- | ----------------------------------- | ----------------------------------------- |
| `let`                      | Local value fixed at initialization | Nobody                                    |
| `var`                      | Local working value                 | The declaring scope and its nested blocks |
| Parameter, prop, loop item | Read-only input                     | Nobody through that binding               |
| `state`                    | Observable value                    | The owning class or component             |
| `derive`                   | Computed value                      | Nobody                                    |

This changes today's mutable `let`. The proposed split makes every writable
local visible at its declaration. Keep `const` for module bindings. During
migration, classify locals by writes, including nested writes and mutating
calls. Flag any code that depends on an alias changing its source for review.
Never silently reinterpret old source under the new rules.

```vex
let before = permissions.rules
var draft = before
draft[0].decision = .deny
```

Only `draft` changes. The same rule applies to struct fields, enum payloads,
lists and maps at any depth, across assignments, arguments and returns.
Mutating methods such as `push` require a writable receiver. A loop reads
the collection as it was at loop entry. A nested write evaluates its indices
once, checks the path and publishes one replacement. A failed check leaves
the original value intact. Use `get` for indices that might be absent.

| Mistake                                       | Proposed diagnostic                                                     |
| --------------------------------------------- | ----------------------------------------------------------------------- |
| `before[0].decision = .deny`                  | Cannot write through `let before`. Use `var` for a local edit.          |
| `rule.decision = .deny` in the loop           | Loop item `rule` is read-only. Update `rules[i].decision` on the owner. |
| `permissions.rules.push(rule)` in a component | Only `Permissions` can write `rules`. Call an owner method.             |
| `allow_count += 1`                            | `allow_count` is derived. Change its input `rules`.                     |

## Where sharing begins

Copying a class reference preserves identity. A fixed binding prevents
rebinding, and still permits calls to public commands. Copying a struct
containing a client copies the reference too. A snapshot of that struct
cannot roll back operations on the client. A borrower must never outlive
the owner, including references captured by callbacks. How the checker
enforces escaping borrows is an open design question.

For [the transcript cursor](../../editor/agent_ui/transcript/plan_panel.vex#L110),
changing `let owner = state_in` to `var owner = state_in` would lose the
update. Make the scan return its updated cursor. The panel instance keeps
the cursor between calls and exposes the latest plan.

```vex
class Panel {
  private state cursor: Cursor? = none

  function read_events(events: List<Event>) -> Plan? {
    let updated = scan(cursor, events)
    cursor = updated
    return updated.latest
  }
}
```

The scan must still recognize appended history and reset on replacement.
Test this separately from value equality. Physical table identity is
unobservable for values and cannot serve as a history identifier.

## Observable behavior before optimization

Run these cases on both backends, then repeat the UI cases with a mounted
component. These are acceptance criteria, not passing tests.

| Setup and action                                           | Required observation                                                                                                |
| ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------- |
| A is denied, B allowed. Filter to B and activate row zero. | A stays denied. B becomes ask. Count changes from one to zero. One observer notification sees both changes.         |
| Retain the input and a snapshot before cycling B.          | Both still show B allowed. A later edit to a local draft changes neither.                                           |
| Remove B before the captured handler runs.                 | Command returns false. No notification.                                                                             |
| Reject a nested edit at an invariant check.                | Restore the prior value and count. No observer sees the rejected edit.                                              |
| Two panels share one client. Close one and cycle B.        | Only the remaining panel updates. Destroying the owner releases the final subscription.                             |
| Start two searches and complete the first one last.        | Under latest-wins scheduling, reject superseded completions. A local snapshot alone gives no permission to publish. |

Start with a simple copying implementation as the correctness reference.
Compare shared storage or in-place updates only where prior values remain
indistinguishable from the reference. Measure a single row edit and repeated
list construction separately. Copying a growing list on every push would
make a linear builder quadratic.

## Decisions to review

1. Is changing local declarations worth the migration cost? Keeping today's
   `const` and mutable `let` also supports these semantics.
2. Should reads of a class through props permit every public command, or
   should some components receive only data and a callback?
3. How should a class hand a callback to a longer-lived host and guarantee
   revocation on destruction? Resolve this before allowing escaping captures.
