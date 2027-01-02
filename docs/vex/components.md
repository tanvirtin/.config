# Draft 07 — Components, events and lifecycle

Provisional design for review. Uses [syntax](syntax.md), [ownership](ownership.md), [reactivity](reactivity.md), [async](async.md) and the [harness](harness.md). No compiler, runtime or host coverage is claimed. The owner creates one permissions client and lends it to two panels. The example assumes unique rule IDs and app helpers for filtering, formatting and choosing the next decision.

## 07.props — Two panels, one client

Use [S5 identity rules](specification.md#s5--publication-events-and-tasks).
The application assigns a stable, non-recycled ID to each logical rule.

```vex
function present_id(rules: List<Rule>, choice: Text?) -> Text?
  match choice
    case some(id) => do
      for rule in rules do
        if rule.id == id then return some(id) end
      end
      none
    end
    case none => none
  end
end
```

```vex
class Permissions(initial: List<Rule>)
  state rules = initial
  derive allow_count = rules.filter(function(rule) => rule.decision == .allow).len

  function cycle(id: Text) -> Bool
    for i, rule in rules do
      if rule.id == id then
        rules[i].decision = next(rule.decision)
        return true
      end
    end
    false
  end
end

component SessionPanel(client: Permissions, filter: Text)
  state choice: Text? = none
  derive selected = present_id(client.rules, choice)

  derive visible: List<Rule> = rules_matching(client.rules, filter)
  derive summary: Text =
    format("%d visible, %d allowed", visible.len, client.allow_count)

  function activate(id: Text)
    if client.cycle(id) then choice = some(id) end
  end

  <svg>
    <Text>{summary}</Text>
    for rule in visible key rule.id do
      <SessionRow rule={rule}
        selected={selected == some(rule.id)}
        on:activate={activate(rule.id)} />
    end
  </svg>

end
```

Props are read-only. Changing the filter preserves panel state. The panel owns one last choice. Selection is its intersection with the full source list. Filtering preserves selection. Deletion makes it absent in the same publication. Each panel independently tracks its reads of rules, count, filter and selection under Draft 05. Replacing a client detaches the old subscriptions and invalidates its handlers before binding the new client. Reset selection on replacement to avoid matching unrelated IDs.

Capture the ID by value. Resolve it against the full current list at delivery, as required by the [filtered action](../../editor/plugins/permissions.vex#L79). Given hidden A and visible B, activating B changes only B and publishes the new count once.

## 07.keyed — Identity across reorder and removal

A key identifies a row within one mounted list. Reordering keeps row state and focus with the key. Filtering out or removing a row ends its lifetime. Reintroducing that key creates a fresh generation. Reject duplicate sibling keys before committing a diff and preserve the previous view.

## 07.events — Delivery and authority

Queue a revocable token. On delivery validate the mount, client binding, row generation and registration before reading captures. Resolve the current handler and run it synchronously in one transaction. Observer writes wait for a later transaction. A stale event performs no work. Index-based dispatch would misdirect an old activation after a reorder.

## Traces

These are proposed outcomes. Start each trace with two panels borrowing one client.

1. **Queued activation.** Queue B in the first panel, remove B, then insert a different B. Revoke old registrations before dropping their captures and edges. Deliver the old token. Neither B receives the event. Expect no additional render, write or notification and zero registrations retaining the old row.
2. **Unmount during a request.** The first panel starts a client-owned request. Unmounting it revokes its registrations, detaches its subscriptions and cancels only panel-owned work. A current success may still publish to the second panel once. A superseded completion publishes nothing. In both cases the first panel is collectable and the completed task releases its handle. Apply [Draft 06](async.md) checks at resume and publication.
3. **Owner teardown.** Queue an activation and begin another request. The outer owner unmounts both borrowers before destroying the client. Revoke authority before cleanup. Drain a late completion and the queued token. Neither can publish or read released state. Repeat teardown and verify no second release. After draining, task, registration, timer and host handle counts return to baseline. Check retained captures separately.

## Diagnostics

Assume a phase enum with five variants. This proposed component misses one.

```vex
component TurnStatus(turn: Turn)
  match turn.phase
    case .running => <Text>Working</Text>
    case .waiting(request) => <Text>{request.title}</Text>
    case .finished => <Text>Done</Text>
    case .failed(err) => <Text>{err.message}</Text>
  end
end
```

Report `uncovered pattern .cancelled` at the match, reference the enum declaration and suggest `case .cancelled => <Text>Stopped</Text>` before the match closes. The match owns one `end` and the component owns the other.

## Paired cases

Each row is required of both backends (bytecode and readable Lua), with the mounted column repeated through the Neovim host adapter. All cases are **unrun**.

| Case                                    | Headless expected                                       | Mounted expected                                               |
| --------------------------------------- | ------------------------------------------------------- | -------------------------------------------------------------- |
| Two panels, one client and close one    | Remaining observer notified once and no write to closed | Only the surviving panel retains subscriptions                 |
| Reorder visible rows                    | Same key identity and `selected` kept                   | Row handle, cursor row and focus target follow the key         |
| Remove selected row, deliver activation | No handler runs and no extra notification occurs        | No handler body, no redraw, hit target dropped                 |
| Unmount during request                  | Current client request may publish once                 | Only the remaining panel observes it                           |
| Repeat owner destruction                | Zero access, zero notifications and teardown once       | Handles, timers and queue entries return to baseline before GC |
| Filter hides, then re-reveals a row     | Rows leave and re-enter as fresh instances              | Old handler for the key never fires                            |
| Missing `.cancelled` arm                | Compile diagnostic with location and recovery           | Same diagnostic and view does not mount                        |

## Host review and open decisions

[Panel dismissal](../../editor/hosts/nvim/panel.vex#L122) calls `item.close`. [Surface registration](../../environment/config/nvim/lua/surfaces/Surface.lua#L56) appends listeners. Neither call establishes per-listener revocation. Draft 08 should define whether closing detaches registrations, how to revoke during dispatch and who owns each callback. Draft 09 should count listeners, keymaps, buffers and retained surfaces across repeated mounts.

Review whether borrowed props need annotations and whether to allocate handlers per render or resolve keys through a shared dispatcher. Either implementation must reject stale tokens before reading captures.
