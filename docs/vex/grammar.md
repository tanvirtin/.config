# Vex Formal Syntax & EBNF Grammar (v0.1)

This document defines the exact lexical structure, formal EBNF grammar, operator precedence, and disambiguation rules for **Vex (`.vex`)**.

It is the reference for `engine/src/lang/vex/{lexer,parser}.zig` and the future `tree-sitter-vex` grammar.

---

## 1. Notation Key

| Notation  | Meaning                        |
| --------- | ------------------------------ |
| `A ::= B` | Production rule                |
| `'tok'`   | Literal terminal token         |
| `UPPER`   | Lexical token class            |
| `A B`     | Sequence                       |
| `A \| B`  | Alternation                    |
| `A?`      | Optional (0 or 1)              |
| `A*`      | Zero or more                   |
| `A+`      | One or more                    |
| `( ... )` | Grouping                       |
| `[a-z]`   | Character class                |
| `~X`      | Negation (any char except `X`) |

---

## 2. Lexical Grammar

### 2.1 Whitespace & Comments

```ebnf
WS           ::= [ \t\r]+
NEWLINE      ::= '\r'? '\n'
LINE_COMMENT ::= '//' (~'\n')*
DOC_COMMENT  ::= '///' (~'\n')*
```

### 2.2 Identifiers & Keywords

```ebnf
IDENT       ::= [A-Za-z_] [A-Za-z0-9_]*
TYPE_IDENT  ::= [A-Z] [A-Za-z0-9_]*
SVG_TAG     ::= [A-Za-z] [A-Za-z0-9_-]*
ATTR_NAME   ::= [A-Za-z] [A-Za-z0-9_:-]*
```

**Reserved keywords (45)**

```text
and        as         async      await      break      checked    const      continue
defer      derive     else       enum       event      export     extern     false
function         for        if         in         invariant  key        let        match
none       not        on         opaque     or         panel      popup      port
return     state      statusline store      struct     test       timer      true
try        use        view       when       while
```

The parser recognizes `end`, `then`, `elseif`, `do`, `case` and `catch` in context. A bare `end` closes a declaration or block. Avoid it as a standalone enum variant. `end: Number` remains a valid field declaration.

### 2.3 Literals

```ebnf
NUMBER      ::= INT ('.' DIGIT+)? EXP?
              | '0x' HEX_DIGIT+
INT         ::= DIGIT ('_'? DIGIT)*
EXP         ::= [eE] [+-]? DIGIT+
DIGIT       ::= [0-9]
HEX_DIGIT   ::= [0-9a-fA-F]

STRING      ::= '"' ( STR_CHAR | STR_ESC )* '"'
STR_CHAR    ::= ~["\\\n]
STR_ESC     ::= '\\' ( [ntr\\"0] | 'x' HEX_DIGIT HEX_DIGIT | 'u{' HEX_DIGIT+ '}' )

BOOL        ::= 'true' | 'false'
NONE        ::= 'none'
```

### 2.4 Punctuation & Operators

```text
( ) { } [ ] < > , . : ; ? ! = -> => .. ..= |
+ - * / % == != <= >= += -= *= /=
/> </
```

### 2.5 Newline & Semicolon Rules

Statements are terminated by `NEWLINE`, `;`, or a block boundary such as `else` or `end`.
A `NEWLINE` is **ignored (line continuation)** immediately after any of:

```text
( [ { , . : -> => = += -= *= /= == != < <= > >= + - * / % .. ..= and or
```

or immediately before `.` (chained member access).
`return`, `break`, and `continue` take an optional expression **only on the same line** (no line break before the operand).

---

## 3. Module & Top-Level Grammar

```ebnf
Program      ::= Item* EOF

Item         ::= UseDecl
               | ExportMod? ( ConstDecl
                            | StructDecl
                            | EnumDecl
                            | 'async'? FnDecl
                            | ExternDecl
                            | StoreDecl
                            | ViewDecl
                            | HostDecl )
               | 'async'? TestDecl

ExportMod    ::= 'export'
TestDecl     ::= 'async'? 'test' STRING Block
```

### 3.1 Imports (`use`)

```ebnf
UseDecl      ::= 'use' ModulePath ( '{' ImportList '}' | 'as' IDENT )?
ModulePath   ::= ( './' | '../' )? IDENT ( '/' IDENT )*
ImportList   ::= ImportItem ( ',' ImportItem )* ','?
ImportItem   ::= IDENT ( 'as' IDENT )?
```

### 3.2 Constants, Structs, and Enums

```ebnf
ConstDecl    ::= 'const' IDENT ( ':' Type )? '=' Expr

StructDecl   ::= 'struct' TYPE_IDENT FieldDecl* 'end'
FieldDecl    ::= IDENT ':' Type ( '=' Expr )? ','?

EnumDecl     ::= 'enum' TYPE_IDENT ( ':' BackingType )? VariantList? 'end'
BackingType  ::= 'Text' | 'Number'
VariantList  ::= Variant ( ','? Variant )* ','?
Variant      ::= IDENT ( '(' ParamList? ')' | '=' Literal )?
```

_Rule:_ `BackingType` (`enum E: Text ... end`) is permitted only on unit enums (no payload params). Tagged enums (`saving(rule_id: Text)`) omit `BackingType`.

### 3.3 Functions (`function`)

```ebnf
FnDecl       ::= 'function' FnName '(' ParamList? ')' ReturnSig? Block
FnName       ::= IDENT ( '.' IDENT )?
ParamList    ::= Param ( ',' Param )* ','?
Param        ::= IDENT ':' Type ( '=' Expr )?
ReturnSig    ::= '->' ReturnType
ReturnType   ::= Type ( ',' 'Error?' )?
               | 'Error?'
```

### 3.4 Typed External Boundaries (`extern`)

```ebnf
ExternDecl   ::= 'extern' 'checked'? ExternTarget ExternMember* 'end'
ExternTarget ::= STRING                      // Lua module path: "agent_ui.permissions"
               | '"c"' STRING                // Native C/Zig dylib: "c" "libtin_raster"

ExternMember ::= 'opaque' TYPE_IDENT
               | 'async'? 'function' FnName '(' ParamList? ')' ReturnSig? ( '=' STRING )?
               | 'event' IDENT '(' ParamList? ')' '=' ExternSubscribe
ExternSubscribe ::= IDENT '(' ArgList? ')'   // e.g. subscribe("changed")
```

_Note:_ `port` remains a reserved keyword in the lexer but currently has no
top-level declaration form.

### 3.5 Reactive Data Layer (`store`)

```ebnf
StoreDecl    ::= 'store' TYPE_IDENT ( '(' IDENT ':' 'Text' ')' )? StoreMember* 'end'
StoreMember  ::= StateDecl
               | DeriveDecl
               | AsyncDerive
               | AsyncAction
               | OnDecl
               | TimerDecl
               | InvariantDecl
               | FnDecl

StateDecl    ::= 'state' IDENT ':' Type '=' Expr
DeriveDecl   ::= 'derive' IDENT ( ':' Type )? '=' Expr
AsyncAction  ::= 'async' ( '(' ActionMode ')' )? FnDecl
ActionMode   ::= 'drop' | 'queue' | 'latest'
AsyncDerive  ::= 'async' 'derive' IDENT '(' IDENT ':' IDENT
                 ( ',' FetchOption )* ','? ')' '->' Type Block
FetchOption  ::= ( 'cache' | 'debounce' ) ':' INT
               | 'keep_previous' ':' ( 'true' | 'false' )
OnDecl       ::= 'on' TriggerList Block
TriggerList  ::= Trigger ( ',' Trigger )*
Trigger      ::= 'mount'
               | 'unmount'
               | PathExpr                    // e.g. policy_changed, editor.diagnostics_changed

TimerDecl    ::= 'timer' IDENT ( 'every' | 'after' ) Expr ( 'when' Expr )? Block
InvariantDecl ::= 'invariant' STRING Expr 'end'
```

A keyed store takes one immutable `Text` parameter. Select an instance before
reading fields or calling actions. Each key has its own state, derives, action
status and subscribers.

```vex
store Session(id: Text)
  state label: Text = id
  function rename(value: Text) label = value end
end

function rename_session(id: Text, value: Text) -> Text
  const session = Session(id)
  session.rename(value)
  return session.label
end
```

The first subscriber mounts the instance. Call the function returned by
`session.subscribe(function() end)` to unsubscribe. Removing the last subscriber
unmounts that key and cancels its pending work. The cache holds weak references.
Keep an instance or its subscription handle alive to preserve state across calls.
After collection, the next lookup starts from the initial state.

An async derive binds a local parameter to a store state of type `Text` or
`Text?`. A missing key cancels pending work and selects `.idle`. The body
returns the declared type `T`. Consumers match the inferred `Async<T>` result
using `.idle`, `.loading`, `.refreshing(value)`, `.ready(value)`, or
`.failed(err, prev)`.

```vex
extern "search"
  async function lookup(term: Text) -> Text
end

store Search
  state query: Text? = none
  async derive result(term: query, debounce: 30, cache: 8) -> Text
    return await lookup(term)
  end
  function refresh() result.invalidate() end
end
```

Each option may appear once. The defaults are one cached key, zero milliseconds
of debounce, and `keep_previous: false`. A cache size of zero disables caching.
Calling `result.invalidate(term)` marks that key stale. A mounted store refreshes
its active key immediately, subject to debounce. Unmounting cancels pending work.

Store async actions return awaitable tasks. Each action has its own concurrency
mode. Plain `async function` inside a store defaults to `drop`.

| Mode     | What happens when another call arrives                                                       |
| -------- | -------------------------------------------------------------------------------------------- |
| `drop`   | The caller receives the active task. The new arguments are ignored.                          |
| `queue`  | Each call receives its own task. Calls start in submission order and skip cancelled entries. |
| `latest` | The active task runs its cancellation handlers before the replacement starts.                |

```vex
extern "drafts"
  async function persist(text: Text)
end

store Draft
  state saved: Text = ""
  async (queue) function save(text: Text)
    await persist(text)
    saved = text
  end
  derive saving: Bool = save.pending
end
```

Read `save.pending` and `save.error` in the store or use `Draft.save.pending`
and `Draft.save.error` outside it. Pending stays true while queued work remains.
`save.reset()` clears the recorded error without cancelling work. Unmounting
cancels active and queued tasks. Store writes before suspension remain visible
until the action or its cancellation handler changes them.

#### Testing async schedules

```sh
vex test --rattle 500 --differential engine/tests/lang/vex/rattle.vex
vex test --rattle-seed 9 engine/tests/lang/vex/rattle.vex
```

`--rattle N` runs each `async test` with seeds 1 through N. Synchronous
tests run once. Each trial loads a fresh module. Seed 1 uses FIFO order.
Later seeds shuffle callbacks ready at the same virtual time and may repeat
store action submissions or unmount and remount an observed store mid-flight.
The scheduler checks store invariants after each step and drains queued work
after the test returns. Each trial is limited to 10,000 scheduler steps.

For each seed, the runner also replays the test with one fault at a time
at each await reached in the original run. A fallible pair receives an error.
A single-value await raises an injected failure. Propagation of that specific
injected failure is expected. Broken invariants and failed assertions still
fail the test.

To reproduce a failure, use `--rattle-seed N` with the same file and filter.
The diagnostic includes the scheduler step, the fault position when applicable,
and a trace reduced by dropping choices that preserve the failure. For example,
`duplicate1=8` means the first decision triggered an extra action submission.

Use deterministic test doubles for host operations. The virtual scheduler
controls Vex callbacks and timers. External I/O and host side effects remain
real and may repeat during replay.

#### Async modules

Use the same `await` expression for standard library functions and host operations.
From a module in the editor root, import the names you need.

```vex
use ./std/time { sleep }
use ./hosts/nvim/ui { input }

export async function ask_name() -> Text?
  await sleep(100)
  return await input("Name: ")
end
```

`sleep` uses the scheduler's timer. In the pure test scheduler it completes on
the next queue drain. `input` returns `none` if the user dismisses the prompt.

#### Direct Neovim bindings

Write new editor integrations in `editor/hosts/nvim` and bind the existing
Neovim API directly. Keep the portable standard library independent of Neovim.
If an API needs a calling convention Vex cannot express, extend the shared
compiler or runtime before adding the feature.

For example, [the LSP module](../../editor/hosts/nvim/lsp.vex) binds
`vim.lsp.buf_request_all` with two typed signatures. Vex builds the position
for each client's encoding and converts the replies into hover lines or
reference locations. The runtime uses Neovim's returned cancellation function
when the lens closes. [InfoLens](../../editor/hosts/nvim/info_lens.vex)
consumes these operations with `await`.

`zig build architecture` checks editor extern declarations against local Lua
modules. Existing bindings are listed by file and symbol. Remove the matching
entry when migrating one to Vex.

#### Declaring an async host function

Declare the arguments and result seen by Vex. For example, a Git adapter could
expose a fallible operation like this.

```vex
extern "tin.git"
  async function diff(repo: Text) -> Text, Error?
end

export async function preview(repo: Text) -> Text
  const patch, err = await diff(repo)
  if let failure = err then return failure.message end
  return patch ?? ""
end
```

The compiler supplies the final callback to the Lua host. The host receives
the declared arguments in order, followed by `done`. Call `done()` for a void
result, `done(value)` for a single result, `done(value, err)` for a fallible
result, or `done(err)` for an error-only result. Errors may be strings or
tables with a text `message`. The runtime validates the result before resuming
the caller and accepts only the first completion.

A host may return a cleanup function. Cancelling a pending operation invokes
it once and ignores late results. Without a cleanup function cancellation
stops delivery while the underlying operation can continue. Async externs
support Lua module functions. Native C operations need a host adapter to
marshal completion back to the event loop.

#### Awaiting a native worker

```vex
extern "vex_worker"
  async function start_work() -> Text
end

export async function run() -> Text
  return await start_work()
end
```

The [worker fixture](../../engine/tests/lang/vex/worker.zig) exports a C ABI
function that borrows a byte pointer and length for the duration of the call.
The [Neovim host test](../../engine/tests/lang/vex/differential.lua) runs it
with LuaJIT FFI inside `vim.uv.new_thread`. Pass the library path and input
string to the worker. Load the library in the worker's Lua state and send
a copied result through a per-request `vim.uv.new_async` handle.

Send once per handle because libuv can coalesce wakeups. On the main loop,
join the finished worker, close the handle and use `vim.schedule` to deliver
the result outside the fast event. Cancellation in this example suppresses
delivery while the native operation finishes. Keep the handle open until the
worker has sent its final wakeup, even if the caller has cancelled.

### 3.6 Reusable Views & Neovim Host Declarations

```ebnf
ViewDecl     ::= 'view' TYPE_IDENT '(' ParamList? ')' ViewBody

HostDecl     ::= HostKind TYPE_IDENT ( '(' HostConfigList? ')' )? ViewBody
HostKind     ::= 'statusline' | 'popup' | 'panel'
HostConfigList ::= HostConfig ( ',' HostConfig )* ','?
HostConfig   ::= IDENT ':' Expr

ViewBody     ::= ViewMember* SvgNode 'end'
ViewMember   ::= StateDecl
               | DeriveDecl
               | TimerDecl
               | OnDecl
               | FnDecl
               | ConstDecl
```

---

## 4. Type Grammar

```ebnf
Type         ::= BaseType '?'?

BaseType     ::= 'Number' | 'Bool' | 'Text' | 'Void' | 'Error'
               | 'List' '<' Type '>'
               | 'Map' '<' Type ',' Type '>'
               | 'function' '(' TypeList? ')' ReturnSig?
               | TYPE_IDENT

TypeList     ::= Type ( ',' Type )* ','?
```

_Restrictions checked in Ring 2 (`checker.zig`):_

- Nested optionals (`T??`) are rejected.
- `List<T?>` is rejected (`nil` holes are forbidden in dense Lua arrays).
- `Map<K, V>` requires `K` to be `Text`, `Number`, or a unit `enum`.

---

## 5. Statements

```ebnf
Block        ::= Body 'end'
Body         ::= Stmt* Expr?

Stmt         ::= BindingStmt
               | AssignStmt
               | DeferStmt
               | ReturnStmt
               | BreakStmt
               | ContinueStmt
               | IfStmt
               | MatchExpr
               | ForStmt
               | WhileStmt
               | ExprStmt

DeferStmt    ::= 'defer' ( 'on_cancel' 'do' Block | CallExpr )
CallExpr     ::= PrimaryExpr PostfixOp* '(' ArgList? ')'

BindingStmt  ::= ( 'const' | 'let' ) BindingPat '=' Expr
BindingPat   ::= Pattern ( ',' Pattern )?    // e.g. const val, err = read(p)
Pattern      ::= '_'
               | IDENT ( ':' Type )?

AssignStmt   ::= LValue AssignOp Expr
LValue       ::= IDENT ( '.' IDENT | '[' Expr ']' )*
AssignOp     ::= '=' | '+=' | '-=' | '*=' | '/='

ReturnStmt   ::= 'return' ( Expr ( ',' Expr )? )?
BreakStmt    ::= 'break'
ContinueStmt ::= 'continue'

IfStmt       ::= 'if' IfCond 'then' Body ( 'elseif' IfCond 'then' Body )* ( 'else' Body )? 'end'
IfCond       ::= 'let' IDENT '=' Expr        // optional narrowing: if let x = opt then ... end
               | Expr                        // strict Bool

ForStmt      ::= 'for' ForVars 'in' Expr 'do' Block
ForVars      ::= IDENT ( ',' IDENT )?        // item | i, item | k, v

WhileStmt    ::= 'while' Expr 'do' Block

ExprStmt     ::= Expr
```

---

## 6. Expressions & Operator Precedence

Expressions are parsed with a **Pratt parser** using these exact precedence levels (lowest → highest):

| Prec | Category       | Operators                                                                                     | Associativity        |
| ---- | -------------- | --------------------------------------------------------------------------------------------- | -------------------- |
| 1    | Logical OR     | `or`                                                                                          | Left (short-circuit) |
| 2    | Logical AND    | `and`                                                                                         | Left (short-circuit) |
| 3    | Null coalesce  | `??`                                                                                          | Right                |
| 4    | Equality       | `==` `!=`                                                                                     | Non-assoc            |
| 5    | Comparison     | `<` `<=` `>` `>=`                                                                             | Non-assoc            |
| 6    | Range          | `..` `..=`                                                                                    | Non-assoc            |
| 7    | Additive       | `+` `-`                                                                                       | Left                 |
| 8    | Multiplicative | `*` `/` `%`                                                                                   | Left                 |
| 9    | Unary prefix   | `-` `!` `not` `try` `await`                                                                   | Right                |
| 10   | Postfix        | `expr(args)` `expr.field` `expr[idx]`                                                         | Left                 |
| 11   | Primary        | literals, `IDENT`, `.variant`, `(expr)`, blocks, `if`, `match`, closures, containers, `<svg>` | —                    |

### Expression Productions

Use `try` to propagate or `catch` to handle the same call locally. Combining both on one call is an error. Each branch of a value-producing `if` must yield a value. Ordinary match alternatives share bindings and a guard. Guarded arms do not establish exhaustive coverage.

```ebnf
Expr         ::= OrExpr

// (Precedence 1..8 follow table above)

UnaryExpr    ::= ( '-' | '!' | 'not' | 'await' ) UnaryExpr
               | 'try' UnaryExpr
               | PostfixExpr ( 'catch' IDENT? 'do' Block )?

PostfixExpr  ::= PrimaryExpr PostfixOp*
PostfixOp    ::= '(' ArgList? ')'
               | '.' IDENT
               | '[' Expr ']'

ArgList      ::= Arg ( ',' Arg )* ','?
Arg          ::= ( IDENT ':' )? Expr         // supports positional & named args

PrimaryExpr  ::= Literal
               | IDENT
               | EnumShorthand
               | '(' Expr ')'
               | 'do' Block
               | IfExpr
               | MatchExpr
               | ClosureExpr
               | ListLit
               | MapLit
               | StructLit
               | SvgNode

Literal      ::= NUMBER | STRING | BOOL | NONE

EnumShorthand ::= '.' IDENT ( '(' ArgList? ')' )?   // e.g. .idle, .saving(rule_id: id)

IfExpr       ::= 'if' IfCond 'then' Body ( 'elseif' IfCond 'then' Body )* 'else' Body 'end'

MatchExpr    ::= 'match' Expr MatchArm* 'end'
MatchArm     ::= 'case' MatchPat ( '|' MatchPat )* ( 'if' Expr )? '=>' Expr
MatchPat     ::= '_'
               | Literal
               | '.' IDENT ( '(' IdentList? ')' )?  // .failed(msg)
               | TYPE_IDENT '.' IDENT ( '(' IdentList? ')' )?
               | 'some' '(' IDENT ')'
               | 'none'
IdentList    ::= IDENT ( ',' IDENT )* ','?

ClosureExpr  ::= 'function' '(' ParamList? ')' ReturnSig? ( Block | '=>' Expr )

ListLit      ::= '[' ( Expr ( ',' Expr )* ','? )? ']'

MapLit       ::= 'Map' '{' ( MapEntry ( ',' MapEntry )* ','? )? '}'
MapEntry     ::= Expr ':' Expr

StructLit    ::= TYPE_IDENT '{' ( StructFieldInit ( ',' StructFieldInit )* ','? )? '}'
StructFieldInit ::= IDENT ( ':' Expr )?             // shorthand: Rule { id, tool }
```

---

## 7. Pure SVG Visual Grammar

SVG elements are first-class expressions (`PrimaryExpr`). Following true SVG semantics, **container tags** (`<svg>`, `<g>`, `<defs>`, `<clipPath>`) never take raw text — only child tags and control flow (`if`, `for`, `match`) — while **text tags** (`<text>`, `<tspan>`) take raw UTF-8 text, `{expr}` interpolations, and nested `<tspan>` tags (zero keyword collisions with English words like `"if"`, `"for"`, `"match"`).

```ebnf
SvgNode      ::= '<' SVG_TAG SvgAttr* '/>'
               | '<' SVG_TEXT_TAG SvgAttr* '>' SvgTextChild* '</' SVG_TEXT_TAG '>'
               | '<' SVG_CONTAINER_TAG SvgAttr* '>' SvgChild* '</' SVG_CONTAINER_TAG '>'

SVG_TEXT_TAG ::= 'text' | 'tspan'

SvgAttr      ::= ATTR_NAME '=' SvgAttrVal
               | ATTR_NAME                          // boolean shorthand: disabled => true
SvgAttrVal   ::= STRING
               | '{' Expr '}'

SvgChild     ::= SvgNode
               | '{' Expr '}'
               | SvgIf
               | SvgFor
               | SvgMatch

SvgTextChild ::= '<' 'tspan' SvgAttr* '>' SvgTextChild* '</' 'tspan' '>'
               | '<' 'tspan' SvgAttr* '/>'
               | '{' Expr '}'                       // inline conditional: {if dirty then "[+]" else "" end}
               | SVG_TEXT                           // raw UTF-8 text outside < and {

SvgIf        ::= 'if' IfCond 'then' SvgChild* ( 'else' SvgChild* )? 'end'
SvgFor       ::= 'for' ForVars 'in' Expr ( 'key' Expr )? 'do' SvgChild* 'end'
SvgMatch     ::= 'match' Expr SvgMatchArm* 'end'
SvgMatchArm  ::= 'case' MatchPat '=>' ( SvgNode | 'do' SvgChild* 'end' )
```

### Standard Pure SVG Element Set

- **Document & Vector:** `<svg>`, `<g>`, `<defs>`, `<use>`, `<clipPath>`, `<rect>`, `<circle>`, `<line>`, `<path>`, `<text>`, `<tspan>`.
- **Interactive Host Control:** `<input value={...} debounce={ms} placeholder="..." prompt="..." on:change={...} on:submit={...} />`.
- **User-Defined Components:** Any UpperCamelCase `view` (`<RuleRow rule={r} on_select={...} />`).

---

## 8. Disambiguation Rules

1. **`<` (Comparison vs. SVG vs. Generics):**
   - Inside `Type`: `<` always opens generic type arguments (`List<T>`, `Map<K, V>`).
   - In **prefix** expression position (`<` immediately followed by `[A-Za-z]` with no space): starts an `SvgNode`.
   - In **infix** expression position: always less-than (`a < b`).
2. **Block boundaries and braces**
   - Close a block with `end`. Use `do ... end` for a block expression.
   - Braces delimit import lists, map and record literals, and SVG interpolation. Use `on:activate={do ... end}` for a multi-statement event handler.
   - Parenthesize a record literal in a condition to disambiguate the header, as in `(Point { x: 1 })`.
3. **SVG Container vs. Text Mode:**
   - Inside `<svg>` / `<g>` / `<defs>` / `<clipPath>`: normal Vex token mode (no raw text) — `if`, `for`, `match`, `{expr}`, and child tags parse unambiguously.
   - Inside `<text>` and `<tspan>`, words like `if`, `for`, `match` and `end` are literal text. Use `{expr}` for dynamic content. A closing tag cannot replace `end` in a container.
4. **Error Binding vs. Normal Assignment:**
   - `const a, b = expr` is valid **only** when `expr` has return type `T, Error?` (enforced during lowering).
   - `a` stays `T?` until control flow proves `b == none`; `const a, _ = expr` keeps `a` as `T?`.
   - `try expr` is valid **only** inside a function/handler whose return signature ends in `Error?`.
5. **Comments vs. Division:**
   - `//` is **always** a line comment. Floating division is `/`; floor integer division is `div(a, b)`.
