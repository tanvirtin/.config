# Vex issues found during editor migration

Use this log for the next language and standard library review. The
[migration roadmap](roadmap.md) tracks which editor behaviors still need
to move.

**No known blocker for the next transcript work.** Rendered output still
depends on a host test, so retiring that test requires equivalent coverage
first.

## Open issues

### VEX-001 — Private extern names collide across modules

**Deferred · Compiler · Workaround available**

The [display helper](../../editor/hosts/nvim/display.vex) privately binds
`math.floor`. The [plan panel](../../editor/agent_ui/transcript/plan_panel.vex)
imports only `cells` and `compact_line`, yet declaring the same private
binding in the panel produced `duplicate function 'floor'`.

To reproduce, change the panel's `round_down` declaration to the following
and rename its call to `floor`. Leave the display helper unchanged.

```vex
extern "math" {
  fn floor(n: Number) -> Number
}
```

The panel currently aliases the binding to `round_down`. This forces
authors to know private names in imported files.

The plan window exposed the same collision between the `lua_type`
bindings in `ui/motion.vex` and `hosts/nvim/api.vex`. The motion module
now names its binding `ease_arg_type`.

**Close when** both backends compile and run the panel with the same
private name in each module, and duplicate declarations in a single
scope still produce a diagnostic. Remove the alias once covered.

### VEX-002 — Inline tests cannot directly project a view

**Deferred · View testing · Host coverage required**

Inside the [panel test](../../editor/agent_ui/transcript/plan_panel.vex)
that binds a nonempty `model`, this expression produced
`undefined identifier 'PlanPanel'`.

```vex
const plan = PlanPanel.project(model)
```

The host can project the exported view. Inline Vex tests check the
model, while the [Neovim integration test](../../environment/config/nvim/lua/agent_ui/transcript/view/PlanPanel_spec.lua)
checks the rendered checklist, title highlight and muted completed text.

**Close when** a typed Vex test can assert on rendered lines and highlight
spans without opening a window on either backend. The eventual API can
differ from the attempted call above. Move the rendering assertions into
Vex and retain host coverage for actual window behavior.

### VEX-004 — A mutable local can change an immutable parameter

**Deferred · Mutation semantics · Needs a language decision**

In [read_events](../../editor/agent_ui/transcript/plan_panel.vex), assigning
`state_in.cursor = cursor` directly produced `cannot mutate 'const' binding
or deeply immutable value`. These lines compile and update the caller's
state on both backends.

```vex
let owner = state_in
owner.cursor = cursor
```

The panel and [scroll tracking](../../editor/agent_ui/transcript/view/Following.vex)
both use this pattern. The spelling leaves readers unsure whether the local
is a copy or a shared reference. Decide what an immutable parameter
guarantees before changing the checker.

**Close when** the language guide specifies how a function can update
caller-owned state, and tests verify direct assignment, assignment through
an alias and the value observed by the caller on both backends. Preserve
per-panel state isolation and incremental history reads.

### VEX-005 — Large host imports can panic during bytecode emission

**Deferred · LuaJIT backend · Workaround available**

The [plan window](../../editor/agent_ui/transcript/view/plan_window.vex)
initially imported both `../plan_panel` and the full
`../../../hosts/nvim/host`. After resolving the private name collision
described in VEX-001, `make -C environment/config/nvim vex` panicked with
`integer does not fit in destination type`. The trace reached
`ljbc_expr.zig` while casting the key index for `.tsets` from the module
initializer. The exact size threshold has not been isolated.

To recreate the import shape, keep the popup types in scope, add the full
host import to the plan window and remove its equivalent
`extern "hosts.nvim.host"` declarations. Run the bundle build. The current
workaround imports the [popup types](../../editor/hosts/nvim/popup.vex)
and calls three host functions through typed externs. This keeps the
implementation out of the importing module but duplicates signatures.

**Close when** a regression fixture exercises table writes with key indices
beyond the instruction's immediate range and both backends return the
expected values. Verify the full host import in the editor bundle before
removing the duplicated signatures.

### VEX-006 — Direct calls to local callbacks can resolve to built-ins

**Deferred · Name resolution · Workaround available**

In the [animation timeline](../../editor/ui/animation.vex), naming the
local `stop_track` callback `cancel` caused `cancel(name)` to report
`cancel() expects an async Task value`. Naming `report_error` locally
as `fail` was more subtle. The code compiled, but the first-frame error test
on both backends aborted at `fail(err.message)` instead of invoking the
local callback. Renaming the bindings and their call sites fixed both cases.
Calling the exported field as `line.cancel("b")` works.

To reproduce, change one local name and its references at a time while
keeping the record field names unchanged. Run
`vex test --differential editor/ui/animation.vex`.

**Close when** local function bindings either take precedence consistently
or produce a diagnostic at the binding that explains the conflict. Cover
both direct calls and passing the callback as a value. Keep tests for
async cancellation and test assertions without a local binding.

## Resolved in the host library

### VEX-003 — Wide labels overflow the plan panel

**Resolved · Neovim display library · 3424f5f**

Clipping by character count let wide labels exceed the panel's 50-cell
limit. [Display helpers](../../editor/hosts/nvim/display.vex) measure
screen cells and preserve combining marks when clipping. The regression
tests include `compact_line("界界", 3)` returning `"界─"`, whitespace
normalization, combining marks and a zero-width limit. The panel also
tests a 200-character wide label.

## Recording a finding

Give each issue a stable ID. Link the affected code, include the smallest
observed failure, and state which migration step it blocks, if any.
Record the workaround and the behavior a regression test should prove.
When another feature hits the same limitation, add that example to the
existing issue. Mark it resolved with the change and test that cover it.
