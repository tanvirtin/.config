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
