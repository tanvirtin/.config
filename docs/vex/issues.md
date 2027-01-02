# Vex issues

Use this log for observed language and standard-library friction. Committed
direction lives in [roadmap.md](roadmap.md).

## Open issues

### VEX-001 — Private extern names collide across modules

**Deferred · Compiler · Workaround available**

The [display helper](../../editor/hosts/nvim/display.vex) privately binds
`math.floor`. The [plan panel](../../editor/agent_ui/transcript/plan_panel.vex)
imports only `cells` and `compact_line`, yet declaring the same private binding
in the panel produced `duplicate function 'floor'`.

To reproduce, change the panel's `round_down` declaration to the following and
rename its call to `floor`. Leave the display helper unchanged.

```vex
extern "math" {
  function floor(n: Number) -> Number
}
```

The panel currently aliases the binding to `round_down`. The plan window hit the
same collision between `lua_type` in `ui/motion.vex` and `hosts/nvim/api.vex`;
the motion module renamed its binding to `ease_arg_type`.

**Close when** both backends compile and run the panel with the same private name
in each module, while duplicate declarations in a single scope still produce a
diagnostic.

### VEX-002 — Inline tests cannot directly project a view

**Deferred · View testing · Host coverage required**

Inside the [panel test](../../editor/agent_ui/transcript/plan_panel.vex) that
binds a nonempty `model`, this expression produced
`undefined identifier 'PlanPanel'`:

```vex
const plan = PlanPanel.project(model)
```

The host can project the exported view. Inline Vex tests check the model while
the [Neovim integration test](../../environment/config/nvim/lua/agent_ui/transcript/view/PlanPanel_spec.lua)
checks rendered lines, title highlight, and muted completed text.

**Close when** a typed Vex test can assert rendered lines and highlight spans
without opening a window on either backend. Move rendering assertions into Vex
and retain host coverage for actual window behavior.

### VEX-004 — Mutable local can change immutable parameter

**Open · Opt-in migration diagnostic available**

From the repository root after building the CLI, run:

```sh
engine/zig-out/bin/vex check --audit-aliases --json --root editor
```

The audit reports writes through mutable local bindings initialized from
immutable parameters or constants. It follows struct, list and map paths,
chained aliases and captured locals. An audit finding exits with status 1.
Ordinary checking and emitted code retain current behavior.

This initial check follows binding initializers, reassignment and branch
joins. A binding either branch reassigns keeps no provenance at the join,
and calls, externs and indirect escapes still need separate analysis. Treat
findings as migration candidates. Review whether each caller expects shared
updates before introducing copies.

In [read_events](../../editor/agent_ui/transcript/plan_panel.vex), assigning
`state_in.cursor = cursor` directly produced
`cannot mutate 'const' binding or deeply immutable value`. These lines compile
and update the caller's state on both backends:

```vex
let owner = state_in
owner.cursor = cursor
```

The panel and [scroll tracking](../../editor/agent_ui/transcript/view/Following.vex)
both use this pattern. See [Draft 00](memory.md) for the proposed distinction
between independent values and borrowed clients.

**Close when** the language guide specifies how a function can update
caller-owned state, with tests for direct assignment, assignment through an
alias, and the value observed by the caller on both backends. Preserve per-panel
state isolation and incremental history reads.

### VEX-005 — Large host imports can panic during bytecode emission

**Deferred · LuaJIT backend · Workaround available**

The [plan window](../../editor/agent_ui/transcript/view/plan_window.vex)
initially imported both `../plan_panel` and the full
`../../../hosts/nvim/host`. After resolving VEX-001, `make -C environment/config/nvim vex`
panicked with `integer does not fit in destination type`. The trace reached
`ljbc_expr.zig` while casting the key index for `.tsets` from the module
initializer. The exact size threshold has not been isolated.

To recreate, keep popup types in scope, add the full host import, and remove the
equivalent `extern "hosts.nvim.host"` declarations. The workaround imports
[popup types](../../editor/hosts/nvim/popup.vex) and calls three host functions
through typed externs, duplicating signatures.

**Close when** a regression fixture exercises table writes with key indices
beyond the instruction's immediate range and both backends return expected
values. Verify the full host import in the editor bundle before removing
duplicated signatures.

### VEX-006 — Direct calls to local callbacks can resolve to built-ins

**Deferred · Name resolution · Workaround available**

In the [animation timeline](../../editor/ui/animation.vex), naming a local
`stop_track` callback `cancel` caused `cancel(name)` to report
`cancel() expects an async Task value`. Naming `report_error` locally as `fail`
compiled, but the first-frame error test aborted at `fail(err.message)` instead
of invoking the local callback. Renaming the bindings and call sites fixed both.

**Close when** local function bindings consistently take precedence or produce a
diagnostic at the binding explaining the conflict. Cover direct calls and passing
the callback as a value, keeping existing async cancellation and test assertion
behavior.

## Recording a finding

Give each issue a stable ID. Link the affected code, include the smallest
observed failure, and state which migration step it blocks, if any. Record the
workaround and the behavior a regression test should prove. When another feature
hits the same limitation, add the example to the existing issue. Mark an issue
resolved only with the covering change and test.
