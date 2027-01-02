# Interactive Neovim popups in Vex

Build an [InteractivePlan](../../editor/std/primitives.vex) from data, then
mount it with the [Neovim host](../../editor/hosts/nvim/host.vex). This keeps
layout and hit testing independent of the buffer and window lifecycle.

```vex
use ../../std/primitives { InteractivePlan, RowHit }
use ./host { mount_interactive, update_interactive, PopupOptions, PopupWindow, PlanHandle }

export function show_target(jump_to: function(Text)) -> PlanHandle {
  const hit = RowHit { row: 0, trigger: "open", action: "jump", value: "target", index: 1 }
  const plan = InteractivePlan { lines: ["one"], spans: [], hits: [hit] }
  const handle = mount_interactive(plan, PopupOptions {
    window: PopupWindow { width: 24, height: 1 },
    on_hit: function(item: RowHit, trigger: Text) { jump_to(item.value) },
  })
  return handle
}
```

The example assumes a module in `editor/hosts/nvim` and takes a `jump_to` callback. Bind a key to `handle.dispatch(handle, "open", none)` to use the
cursor row. Passing an explicit row uses a zero-based index. Text spans
use one-based lines and zero-based byte columns.

Use `update_interactive(handle, plan)` to replace the lines, highlights and
hit targets together. Check `handle.is_valid(handle)` before applying an
asynchronous result. Call `handle.unmount(handle)` when the owner closes.

[InfoLens](../../editor/hosts/nvim/info_popup.vex) shows how to reserve space
with `VirtualLines`, reposition a window with `PopupPosition`, and stop a
pending request when the user closes the popup. Its [model and async
store](../../editor/hosts/nvim/info_lens.vex) handle partial LSP results.

Run the popup tests from the repository root with
`engine/zig-out/bin/vex test --differential editor/hosts/nvim`.
