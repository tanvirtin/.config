# Syntax study A — Blocks, patterns and errors

The redesign adopts `end` blocks, exhaustive matching and explicit
fallibility as its direction. Detailed spellings remain proposals. Compare
[functions and errors](functions.md) with the [current grammar](grammar.md).
This study changes the surface spelling of earlier drafts. It leaves their
open semantic questions open. Examples are illustrative and uncompiled.

## Read a complete operation

The [permissions panel](../../editor/plugins/permissions.vex#L43) currently
mutates through a temporary list and rule. Try a direct update by stable ID.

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
    case .ask   => .deny
    case .deny  => .allow
  end
end

class Permissions(initial: List<Rule>)
  state rules = initial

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

This is the same [draft 01](values.md) operation. The loop index is valid
only during the synchronous search. The final expression of a value-returning
function supplies its result. Use `return` for early exits. A named function
and an inline `function(x: T) ... end` share one body syntax.

## Give each delimiter a job

| Situation                    | Candidate spelling                                             |
| ---------------------------- | -------------------------------------------------------------- |
| Declaration or function body | Header, members or statements, `end`                           |
| Branch                       | `if condition then ... elseif condition then ... else ... end` |
| Loop                         | `for item in rows do ... end` or `while ready do ... end`      |
| Multi-statement expression   | `do ... end` with a final expression                           |
| Record construction          | `Rule { id: "read", decision: .ask }`                          |
| Sequence and map             | `[first, second]` and `Map { "read": .ask }`                   |
| Member and method            | `rule.id` and `permissions.cycle(id)`                          |
| Template                     | Paired tags with `{expr}` interpolation                        |

Keep braces for literal data and interpolation. No bare table literal,
implicit receiver, colon call, dynamic field insertion, numeric truthiness
or automatic multiple-result expansion. A list is dense and zero-based.
A record has declared fields. A map has one key type and one value type.
Use lowercase `and`, `or`, `not` with Boolean operands. Retain `!=`.

Newlines separate adjacent statements and members at the same nesting level.
Continue after an unfinished operator or inside parentheses and literals.
A bare `return` ends at the newline. A line starting with `(` or `[` never
silently extends a complete statement above it. A same-line body is valid
when its terminator is explicit, as in `if done then return end`.

## One pattern language

```vex
enum Load
  idle
  loading
  ready(rule: Rule)
  failed(error: Error)
end

function label(load: Load, selected: Text) -> Text
  match load
    case .idle | .loading => "Waiting"
    case .ready(Rule { id, decision: .deny }) if id == selected => "Blocked"
    case .ready(Rule { id, .. }) => id
    case .failed(err) => err.message
  end
end
```

- Evaluate the subject once. Choose the first matching arm whose guard
  succeeds. Bind names only within that guard and arm. No fallthrough.
- A bare identifier binds an immutable local. A leading dot selects an enum
  variant. A named constant cannot silently become a value comparison. Use
  a guard for comparison with an existing local. Diagnose shadowing there.
- `Rule { id }` abbreviates the field pattern `id: id`. List every field or
  acknowledge the remainder with `..`. Reject repeated names and unknown fields.
- Alternatives separated by `|` must bind identical names and types. A guard
  applies to the entire alternative. A guarded arm contributes no guaranteed
  coverage. Report a missing witness and flag fully unreachable arms.
- Keep `none` and `some(pattern)` for optional patterns. Use `if let` for a
  single conditional destructure. Plain `let` accepts only irrefutable patterns.
  Keep range and sequence patterns out of the first experiment until a real
  case justifies their checker complexity.
- Each `case` takes an expression. For multiple steps use `=> do ... end`.
  The explicit `case` allows the parser to find the next arm without commas.
  Compare its repetition with the current shorter brace form on long matches.

For example, deleting the second `.ready` arm above must produce an uncovered
`.ready(_)` diagnostic even though the guarded arm mentions the same variant.
Adding a variant to `Decision` must point at the incomplete `next` function.

## Keep absence separate from failure

```vex
function find(path: Text, id: Text) -> !Rule?
  let file = try open(path)
  defer file.close()

  let rules = try read_rules(file)
  for rule in rules do
    if rule.id == id then return rule end
  end
  return none
end

function describe(path: Text, id: Text) -> Text
  let found = find(path, id) catch err do
    return err.message
  end

  match found
    case some(Rule { decision: .deny, .. }) => "Blocked"
    case some(_) => "Review"
    case none => "Missing"
  end
end
```

Read `!Rule?` as a fallible operation with a successful result of type
`Rule?`. Prefix `!` is restricted here to the return signature. `try`
propagates a failure to a fallible caller. `catch err do ... end` handles
one locally. Propose `fail err` to originate a failure. Ordinary `return`
always succeeds. Never discard a failure implicitly.

For the example assume `close` is infallible. An open failure registers no
cleanup. A read failure, a successful match and a missing match each close
the file once. Deferred calls evaluate arguments at registration and run
in reverse order on scope exit. Reserve cancellation details for draft 06.

Use `(try find(path, id)) ?? fallback` when both operators occur. Require
parentheses for a mixed propagation and fallback expression in this study.
The fallback handles a successful miss only. Today's [error pairs](language.md#errors)
and host traps require a separate migration decision in draft 03. Do not
automatically turn a bounds violation into a missing record.

## Historical review checklist

The [consolidated decisions](specification.md#review-gates) supersede the spelling questions below. Keep the recovery and formatting cases for implementation.

1. Format a nested component, a five-arm match and a short callback in both
   dialects. Count closing lines, compare indentation and inspect error recovery
   after deleting an inner `end`. Diagnostics should name the opening construct
   and its location. Check collisions with new reserved words in user code.
2. Compare a uniform `case` prefix with compact arms. Check nested guards,
   multiline bodies, alternative binding mismatches and missing variants.
3. Compare `!T` with a spelled-out fallible signature on functions, callbacks
   and async actions. Test missing data, explicit failure and host exceptions
   separately. Decide whether optional destructuring earns a `some` spelling.
4. Choose one canonical spelling per construct before changing the parser,
   formatter, highlighting or documentation of shipped syntax. Preserve
   behavior across formatting and require a migration path for old sources.
