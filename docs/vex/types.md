# Vex design draft 02 — Types, optionals and collections

Proposal for review. Builds on [Values and changes](values.md). The
[current reference](language.md#values-and-control-flow) describes what runs.

## Name the shape before indexing it

The [plan panel](../../editor/agent_ui/transcript/plan_panel.vex#L38)
looks up a list of strings and assumes positions zero and one hold a glyph
and a highlight. An empty list is a present value. It bypasses the fallback
and traps at [render time](../../editor/agent_ui/transcript/plan_panel.vex#L163).

```vex
struct Mark {
  glyph: Text
  highlight: Text
}

function mark(icons: Map<Text, Mark>, status: Text) -> Mark {
  return icons[status] ?? icons["pending"] ??
    Mark { glyph: "○ ", highlight: "UiMuted" }
}
```

Render with `icon.glyph` and `icon.highlight`. A missing field is a
construction error. A missing key is ordinary absence. If a host still
sends lists, validate the shape once at ingestion. Report malformed input
with its key and expected fields before publishing the new map. Preserve
the last valid map on failure. The host adapter owns that compatibility cost.

## Inference stops at ambiguity

Use nominal structs for named fields, enums for alternatives and lists for
variable-length sequences. Require types on parameters and non-void function
results. Infer locals from an initializer or a known destination. Do not
invent a dynamic type for an empty collection or absent value.

```vex
let rows = entries ?? []
var marks: Map<Text, Mark> = Map {}
let selected: Mark? = none
```

Here `entries` has type `List<Entry>?`. The fallback inherits `List<Entry>`.
Without that context, diagnose `let rows = []` at the literal and suggest
`let rows: List<Entry> = []`. Reject mixing unrelated element types.

## Absence has one meaning

- `T?` adds one case, `none`. Only `Bool` is a condition. `if let` binds a
  present value once. `false`, zero and empty text are all present.
- `??` evaluates operands left to right, once each, stopping at the first
  present value. A chain ending in a required value yields a required value.
- Reject nested optionals and optional collection elements or map values in
  this draft. They would overload missing entries or introduce list holes.
  To distinguish an absent key from an explicit clear, use a payload enum
  such as `enum Override { clear, set(value: Text) }` inside the map.
- Keep a failed operation distinct from a successful lookup that found
  nothing. Draft 03 must specify how a fallible lookup returns both cases.

## Reads, writes and invalidation

| Operation | Contract |
| --- | --- |
| `items.get(i)` | Returns `T?`. Negative, fractional, nonfinite and out-of-range numbers yield `none`. |
| `items[i]` | Requires a valid zero-based index. Reject provably invalid literals. Otherwise check before access and diagnose the index and length on failure. |
| `items[i] = value` | Replace an existing item in a writable root. Never extend or create holes. Use `push` to append. |
| `icons[key]` | Returns `Mark?`. Missing keys yield `none`. |
| `icons[key] = mark` | Insert or replace in a writable root. Use `remove(key)` for deletion. |
| `icons[key].glyph = text` | Reject the optional intermediate. Extract a working value, edit it and write it back explicitly. |

All checks precede publication. A failed write leaves the collection and
observer counts unchanged. Carry the current key types forward. Reject NaN
keys before either lookup or insertion. No map iteration order is promised.
Use an ordered list for visible rows. A loop index belongs to the snapshot
being iterated. After a filter, reorder or suspension, look up the current
row by stable ID as in [draft 01](values.md).

## Cases to run on both backends

1. Known status wins over pending. Missing status uses pending. Missing both
   uses the literal. Count fallback calls to verify short-circuit behavior.
2. Reject a missing `highlight` at construction. Reject a malformed legacy
   icon during ingestion and verify the previous map still renders.
3. Check `false ?? true` using a `Bool?` holding false. Repeat with zero
   and empty text. Distinguish an absent override from `.clear`.
4. Check empty, first, last and one-past-end reads and writes. Exercise
   negative, fractional, NaN and infinite indices on both access paths.
5. Update a map copied from a snapshot. Verify the original and its observer
   count are unchanged. Repeat with a nested list value.

## Open tradeoff

Checked subscripting still permits runtime failure. Compare it with requiring
proof for direct access and optional lookup everywhere else. Try both on the
[cursor scan](../../editor/agent_ui/transcript/plan_panel.vex#L110) and
permissions loop before choosing. A bounds proof must expire when the
collection changes. Avoid relying on a stale length across an async boundary.
