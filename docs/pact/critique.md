# Pact design review and acceptance examples

The goal is a useful, typed plugin in one Pact file with zero handwritten
Lua. Count every adapter the author has to maintain. Keep SVG as the visual
vocabulary and host declarations outside it.

## 1. Make type mistakes visible before rendering

Build with `cd engine && zig build`, then run `sh tests/pact_contracts.sh`
from there. The script compiles independent programs through the Neovim
target. A failed expectation exits 1. Inspect the reported source location
and message when adding each check to the compiler's unit tests.

```pact
model Card {
  label: Text
  kind: "permission" | "elicitation"
}
port Ask {
  in card: Card
  out choose(label: Text)
}
export view Probe(ask: Ask) {
  <svg>
    <text on:activate={ask.choose(ask.card.label)}>{ask.card.label}</text>
  </svg>
}
```

The first run accepted all four mistakes below. The compiler now rejects
them, alongside missing arguments and unknown model fields. The table
gives intended wording. The compiler suggests a correction for an unknown
type, model field, variant or literal direction when exactly one candidate
is one insertion, deletion, substitution or adjacent swap away. For example,
`rwo` suggests `row`. A field named `cest` with candidates `cost` and `cast`
gets no suggestion.

| Change one expression | Diagnostic to aim for | Keep working |
| --- | --- | --- |
| Declare `label: Txet` | Unknown type Txet. Did you mean Text? | Explicit Any and forward model references |
| Call `ask.choose(false)` | Ask.choose argument label expects Text, got Bool | Passing a Text field |
| Read `ask.card.label.typo` | Text has no field typo | Reading a declared field on Card |
| Compare kind to `"permisson"` | Expected permission or elicitation | Comparing with either declared variant |

The 49 CLI cases include a view receiving `cards: List<Card>`, copying
it into `state items = cards`, and deriving `rows = slice(items, 1)`.
Inside `for card in rows key card.label`, the compiler can still check
`card.kind` against the declared variants. Compiler tests also exercise
nested lists and dependent derives declared out of order.

Dynamic values can still bypass checks. Examples include untyped parameters,
host values with no schema and heterogeneous arrays inferred as List<Any>.
The probes cover references inside views. They do not guarantee that an
external caller supplies valid data or that every component attribute
matches a parameter.

## 2. Remove duplicated state and unnecessary ports

[AskCard](../../environment/config/nvim/pact/ask_card.pact) and
[its adapter](../../environment/config/nvim/lua/agent_ui/transcript/status_line/ask.lua)
now use optional values in place of nine presence flags. There
were 36 `has_*: Bool` declarations across production views at review time.
Some flags encode independent state. Only collapse a pair when absence is
the sole meaning of the flag.

The compiler checks the narrowed type in the body of `when let`. The
binding is unavailable in the `else` branch and after the block.

```pact
when let message = ask.card.error_text {
  <text fill="UiError">{message}</text>
}
```

Test absent, present but empty, and populated values. Only absence skips
the branch. Within the branch the binding has type Text. Reading it outside
the branch must fail. Keep permission-only data off elicitation variants.

For a title that just displays Text, try a direct parameter first.

```pact
export view Title(title: Text) {
  <svg><text fill="UiTitle">{title}</text></svg>
}
```

Compare with TitleBlockModel and TitleBlockPort in
[transcript_blocks.pact](../../environment/config/nvim/pact/transcript_blocks.pact).
Count the caller code too. Keep a port when the component needs a live
service or an action contract.

## 3. Follow a gesture into the real host

AskCard declares `ask.choose(choice.key_label)`. The transcript adapter
returns chunks from the projected plan. Chunks preserve styling but do
not carry the plan's dispatch function. This observation alone does not
establish that keyboard handling is broken.

Render two choices, focus the second, insert a new first row, then activate.
Assert the original choice reaches the real handler exactly once. Repeat
after removing the focused choice and ensure no stale handler fires.
The current index-prefixed IDs change on reorder. Prefer a stable request
and choice ID. Test duplicate keys within one list and equal keys in
different lists. Define whether duplicates reject the update or raise a
diagnostic before relying on retained focus.

Require an interactive mount to report an unbound action. Allow deliberate
static previews. Test both paths against the same view.

## 4. Define which editor a plugin sees

| Scenario | Observable result |
| --- | --- |
| Show A at line 3 and B at line 20 in two splits. Focus B and edit it. | Each statusline shows its own name and cursor. Only B gains the modified marker. |
| Show the same buffer in two windows at different lines. | Both show the same modified state and retain separate cursors. |
| Open diagnostics in A, move focus into the popup, activate a diagnostic. | Jump in A using the declared line and column units. A deleted source buffer yields a controlled failure. |
| Reload twice, activate once, then deactivate. | One dispatch. No remaining owned commands, mappings or subscriptions. A second instance stays alive. |
| Start search A, then B. Deliver B before A. Close before another reply. | B remains visible. Late replies cannot reopen a closed surface or steal focus. |

For a burst of 500 updates record render count, elapsed time and final
state. Preserve every user action even if intermediate paints coalesce.

## 5. Keep SVG and terminal measurements honest

The current flow convention overloads group direction and rectangle
children. During migration preserve existing views, diagnose misspelled
flow values, and keep SVG text direction available. Resolve layout into
positioned text, groups and sibling rectangle geometry. Avoid custom row
and column elements.

Render `A界é👩‍💻` followed by a highlighted action. Compare the action's
display column with Neovim's measured width and its highlight start with
the UTF-8 byte length. Resize across the wide character and combining
sequence. No partial glyph, displaced highlight or incorrect action target
should appear. Repeat with a hidden conditional icon and a trailing hidden
child. Compare shared text and spacing behavior across backends, allowing
host-specific styling.

## 6. Measure whether the language earns its cost

Start with the statusline and diagnostics popup. Compare with idiomatic Lua
on the same Neovim build. Include activation, cleanup and any adapter code.
Record handwritten lines, files edited to add one field, cold activation,
warm update time, and time to diagnose a deliberate field typo. Track
generated runtime size separately. A newcomer should be able to finish
the statusline in ten minutes without reading Neovim API docs.

Use failures in the same fixtures across backends to identify layout and
interaction decisions that belong in shared lowering. For embedded Lua
helpers, consider independently lintable source embedded at build time.
Measure the change against the same fixtures before moving more code.
