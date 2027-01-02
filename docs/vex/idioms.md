# Draft 10 — Library and application idioms

Provisional study for the [language reset](roadmap.md#pre-m6-language-reset). Uses [syntax](syntax.md) and drafts [01](values.md), [04](ownership.md), [06](async.md), [07](components.md), [08](hosts.md) and [09](runtime.md). No compiler or host coverage is claimed. Every example below is a proposal. Every check is **unrun**.

## 10.edit — One value, one owner

A panel never mutates a filtered copy. It names a stable ID and asks the owner.

```vex
class Permissions(initial: List<Rule>)
  state rules = initial
  derive allow_count = rules.filter(function(rule) => rule.decision == .allow).len

  function cycle(id: Text)
    for i, rule in rules do
      if rule.id == id then
        rules[i].decision = next(rule.decision)
        return
      end
    end
  end
end
```

The loop index lives only for the synchronous search. Start with hidden A and visible B. Keep a snapshot, then send B’s ID from [SessionPanel](components.md). B changes from allow to ask, the count drops from one to zero and the old snapshot still says allow. Publish once under [Draft 05](reactivity.md). A removed ID causes no write.

## 10.share — One client, two panels

Ownership lives at the outer scope. Panels borrow. Closing one revokes only its registrations.

```vex
function run(host: PanelHost) -> !Void
  let permissions = Permissions([
    Rule { id: "a", decision: .deny },
    Rule { id: "b", decision: .allow },
  ])
  defer permissions.destroy()

  let first = try host.mount(permissions, "a")
  defer first.close()
  let second = try host.mount(permissions, "b")
  defer second.close()

  first.close()
  try host.activate(second, "b")
end
```

Here `PanelHost` is a synchronous fixture adapter for the two mounts. Closing is idempotent. A failed second mount still releases the first. Deferred calls run in reverse, so both panels detach before the client releases. A panel field must never store the borrowed client past its owner. The checker rejects that escape per [draft 04](ownership.md).

## 10.latest — Only the newest completion publishes

```vex
class Search(index: Index)
  state results: List<Hit> = []

  async(latest) function search(query: Text) -> !Void
    let hits = try await index.find(query)
    results = hits
  end
end
```

Starting a second search retires the first before cancellation is requested. Resumption checks owner liveness, generation and task identity. A superseded completion still runs cleanup and publishes nothing, per [draft 06](async.md).

Drive A, B, B-success, A-failure, C, destroy, C-success. Only B changes results. A cannot surface an error and C cannot revive the owner. Repeat with a current failure to verify the error reaches the caller and pending state clears.

## 10.design — Library or language

Keep a rule in the library unless every caller needs it. Choose a language feature only when it changes what a reader can prove. Match arms earn syntax because coverage is checkable. `defer` earns syntax because release order is local and visible. Formatting, date math and sorting stay functions. Map iteration order is unspecified, so ordered display uses a list. Avoid adding syntax for a single client that immediately undoes it.

## 10.harness — Apply it to the agent harness

Replay a [harness turn](harness.md) through a headless runner and two panels. Display a request in both, accept once by request ID, then replay the second click after one panel closes. The session consumes the pending request before invoking the adapter. Expect one adapter call. Stop the turn and deliver a queued chunk. Neither path may publish stale text. Keep permission policy in the application.

## 10.reject — Alternatives not chosen

- Ambient host lookup for editor APIs. Rejected by [draft 08](hosts.md), because capability sets must stay explicit and narrowable.
- Pending flags to prove a late callback is safe. Rejected by draft 06. Identity and generation checks decide publication.
- Automatic conversion of host traps into absence. Rejected by [draft 03](functions.md). A bounds violation stays a visible failure.
- Finalizers to release resources. Rejected by [draft 09](runtime.md). Release is driven by `defer` and teardown.
- Shared storage as a user-visible rule. Rejected by draft 01. Optimization must remain indistinguishable from the copying reference.

## 10.checks — Paired unrun cases

Both backends, headless and mounted, all **unrun**.

| Case                              | Expected                              |
| --------------------------------- | ------------------------------------- |
| Filter hides A, activate row zero | Only B changes, one notification      |
| Two panels, close one, cycle B    | Surviving panel notified once         |
| Start A then B, finish A last     | A publishes nothing, cleanup runs     |
| `cycle` on removed ID             | No write or notification              |
| Import private helper             | Diagnostic at the import, no mount    |
| Repeat destroy then drain         | Counters return to baseline before GC |

Consolidate the proposed syntax and contracts next. Treat `PanelHost` as fixture vocabulary. Decide during review whether a removed ID warrants a result or a silent no-op.
