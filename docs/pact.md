# Pact

**Design proposal • reactive application framework for Neovim • `.pact`**

Pact is a proposed language and runtime for building interactive applications
inside Neovim. People and agents compose the same reusable components,
bind them to live data and define how they respond to input. The agent
editor is the first application. A reader can follow a conversation,
inspect a proposed change beside unsaved code, answer a permission request,
and return to the same place while several agents keep working.

**Design for an open vocabulary.** A user should be able to replace the
transcript, invent a layout, add a visual primitive or use an editor feature
we have never considered. Ordinary customization should require no compiler
fork. The first build is small so we can measure it. It sets no limit on
what people can create. See [extending the language](#extending-the-language).

The central question for a view author is **what should survive a redraw?**
A tool call keeps its identity when its output changes. A reader keeps their
place while another window follows the tail. A draft outlives a failed send.
A file remains the user's file when its decorations disappear.

The name puts the responsibility in plain sight. Tin owns the application.
A view describes the presentation of live data. The first compiler will
use Zig to lower Pact into typed IR and emit Lua for Neovim. See the
[portability contract](pact/roadmap.md#what-a-port-must-preserve).

**Start here if you are picking up the work.** Read the [milestone plan](pact/roadmap.md),
[the first build](#first-build) and [the experiment record](#experiment-record). There is no Pact parser,
runtime, file association or published API yet. Every Pact example below
is a hypothesis. Explore the [workspace source examples](pact/README.md)
for the proposed application, including VGit, search and the agent harness.
The first deliverable is a running comparison with today's UI.

| If you want to… | Start here |
| --- | --- |
| Handle input during streaming | [Interaction and the Neovim event loop](#interaction-and-the-neovim-event-loop) |
| Understand state, events and updates | [Reactive applications](#reactive-applications) |
| Walk through the editor in Pact | [Workspace](pact/workspace.pact) and [interaction scenarios](pact/README.md) |
| Give an agent a live interface | [Components in replies](#live-components-in-agent-replies) |
| Customize a file or split | [Buffer and window ownership](#customizing-real-buffers) |
| Explore the proposed syntax | [Editor examples](#what-the-full-editor-might-look-like) |
| Invent a widget or layout | [Extensions and overrides](#extending-the-language) |
| Write a painter | [Rendering in Pact](#writing-the-renderer-in-pact) |
| Implement a compiler | [From source to frame](#how-source-becomes-a-frame) |
| Find existing owners | [Application map](#map-the-existing-application-before-replacing-it) |
| Assess a guarantee | [Verification responsibilities](#verification-responsibilities) |

## Reactive applications

A user should be able to ask an agent for a tool, use it immediately,
edit its source and keep it after the conversation ends. A developer
should be able to build the editor itself with those same components.
The difference is the authority granted by the host.

Start with [the live test runner](#live-components-in-agent-replies).
An agent supplies a component once. A test process supplies results.
A reader types a filter and opens a trace while more results arrive.
These three activities run independently. The model can go offline and
the filter, trace and source navigation must still work.

### What a component owns

| Construct | Meaning | Test runner example |
| --- | --- | --- |
| Parameter | Read-only input owned by a parent or host | The runner owns failures and progress |
| `state` | Local value initialized once per mounted identity | Filter text and expanded failure ID |
| `derive` | Pure computation tracked by its inputs | Matching failures depend on names and the query |
| `on` | A gesture can change local state or request a host action | Toggle a trace locally, ask the host to open a file |
| `key` | Preserve identity when a collection changes order | A new failure above the open trace cannot steal it |

Keep the expanded ID in the panel so filtering out a row and showing it
again restores the trace. Scope the panel to the run ID. A new run gets
fresh state, a revision of the same run keeps it. Two independently
mounted panels can filter one feed differently. Moving a mount preserves
its state. Saving source never captures a live subscription.

### What the compiler and runtime owe the author

The compiler resolves reads and writes and rejects cycles in derived
values. Track dependencies through helper calls and conditional branches.
When precision is uncertain, invalidate a larger region and preserve
correctness. Authors should never maintain a second list of dependencies.
Start with a simple evaluator before optimizing incremental updates.

A gesture commits its local writes together. A derived value cannot write
state or start a job. Effects such as file access and subscriptions have
an explicit owner, a cancellation path and a lifetime bounded by that
owner. Rendering twice must never send a prompt or launch a second test.
Suspend invisible painting independently from the underlying job.

A progress-only update should leave the filter, focus and trace alone.
Changing the query should update the visible rows without querying the
runner. Reordering failures should move keyed rows without reassigning
selection. A rerun request must recheck the current run and authorization.
These outcomes matter more than a particular reconciliation algorithm.

### Prove reactivity before growing the framework

After the first static projection, replay a recorded mix of input,
progress, reordered failures, disconnect and remount. Compare each
committed result against a full reevaluation using the same model and local
state. Count actions separately. Instrument which expressions reran, which
regions changed, input latency and subscriptions left after disposal.
Show that the reactive version removes real coordination code from the
host. If it only moves that code into per-component adapters, revise the
language before adding more features.

## One session, two readers

Imagine opening a transcript in two splits. One window is at the bottom.
The other is reading an earlier diff. A tool reports completion with a copy
of the diff it already sent. A second tool sends a failure without having
sent a start. The transcript must show the edit once, show the failure,
advance the first window and keep the second reader anchored.

Here is a candidate for the smallest useful source file.

```pact
view Tools(thread: Thread) {
  buffer generated key thread.id {
    for turn in thread.turns key turn.id {
      for call in turn.tools key call.id {
        tool call.title {
          status: call.status
          diffs: call.diffs
        }
      }
    }
  }
}
```

The host projects events into an ordered model. A repeated update changes
the existing call. An update arriving first can create a call. The view
doesn't merge events or deduplicate text. Two distinct calls may legitimately
contain identical diffs. The renderer uses one keyed region per call.

The first experiment can render just this projection. A complete transcript
must preserve interleaving of replies, tools, plans and errors. Grouping all
tools after each reply would lose information.

## Customizing real buffers

A view chooses a relationship to editor state. The host grants access to a
specific target when mounting it. Source code cannot pick an arbitrary
buffer by number or acquire additional permissions.

| Target | What Pact may own | What stays with the host |
| --- | --- | --- |
| Attached buffer | Its signs, highlights, inline text, virtual lines and explicitly registered actions | File contents, modified state, undo, marks, diagnostics and other plugins |
| Generated buffer | Rendered lines, decorations and identity of logical regions | Session history and lifetime of the underlying resource |
| Editable field | Layout, placeholder and bindings to input events | Editing, completion, selection, undo, input methods and draft storage |
| Window showing a buffer | Opted-in local presentation and anchor policy | Focus, cursor, scroll and folds unless the user delegates a specific behavior |
| Pixel surface | Its own image and placement | Editor cells underneath it and terminal capabilities |

For example, a review overlay can show proposed edits in an ordinary Lua
file without changing a byte of the file.

```pact
view Review(file: Source, review: ReviewModel) {
  buffer attached file {
    for change in review.changes key change.id {
      sign change.start {
        glyph: "+"
        color: added
      }
      highlight change.range {
        color: proposed
      }
      virtual_lines change.preview {
        below: change.finish
      }
    }
    on inspect => open_diff(review.selection)
  }

  window current {
    wrap: false
    gutter: automatic
  }
}
```

`file` is a host-issued reference. `review.changes` carries positions against
a specific buffer revision. The preview is data, even if its text looks like
Pact source. The gutter and wrapping apply only to the selected split.
Use buffer decorations when all splits should see them. If a feature requires
per-window marks, require an appropriate host capability or report it as
unsupported. A shared persistent extmark cannot implement that promise alone.

A possible host call, shown as pseudocode in Lua, is

```lua
local view, err = views.mount('Review.pact', {
  buffer = current_buffer,
  window = current_window,
  model = { file = source, review = review },
  actions = { open_diff = open_diff },
})
if err then return nil, err end
```

The caller later supplies a new model revision or disposes the mount.
The host maps a key or mouse gesture to the named `inspect` event. It refuses
conflicting mappings unless the user explicitly opts in. Applying a patch
is a separate authorized editor action that rechecks the revision. Rendering
never edits a file to simulate a preview.

**Required behavior for attached buffers**

1. Read the live buffer, including unsaved edits. Capture its change tick
   alongside the model revision. Distinguish byte offsets from screen cells.
2. Track moving positions with editor anchors where appropriate. An anchor
   moving with text does not prove a proposed edit is still valid. Discard
   stale ranges and request a fresh projection.
3. Scope marks to the mount. Reuse bounded namespaces, track owned handles
   and remove only those handles. Do not clear another mount's decorations.
4. Keep window state separate for each split. Restore a local setting only
   if the mount still owns it and the user has not changed it. Avoid competing
   owners for the same option.
5. Detach on unload, wipe or explicit disposal. Cancel pending work, ignore
   late callbacks and release subscriptions exactly once. Never save, reload,
   replace or close the user's source buffer as part of disposal.

Test with a modified file, two windows, a foreign sign, a user mapping,
tabs, emoji and combining characters. Edit during a pending render, detach
twice, then undo. Compare bytes, modified state, undo behavior, focus,
unrelated marks and local window settings against an undecorated run.

## What the full editor might look like

The following examples extend the first grammar. Each new feature needs a
real caller and a test before entering the language.

### Transcript and composer

```pact
component Entry(block: Block) {
  match block {
    Reply(reply) => markdown reply.text {}
    Tool(call) => tool call.title {
      status: call.status
      diffs: call.diffs
      output: call.output
      fold: remember
    }
    Plan(plan) => checklist plan.items {}
    Notice(note) => text note.message { color: note.role }
    Terminal(term) => terminal term.snapshot {}
  }
}

view Conversation(thread: Thread, draft: Draft) {
  buffer generated key thread.id {
    column {
      scroll {
        grow: 1
        for block in thread.blocks key block.id {
          Entry(block)
        }
      }
      row {
        text thread.agent { color: accent }
        spacer {}
        text thread.status {}
        meter thread.usage {}
      }
      input draft.text {
        placeholder: "Ask anything…"
        max_rows: 8
        on submit => send(thread.id, draft.id)
        on cancel => cancel_turn(thread.id)
      }
    }
  }
  window current {
    follow: if_at_end
    anchor: first_visible_block
  }
}
```

Here `Block` is an illustrative closed union of five display forms. The
adapter must account for every existing block kind before replacement.
Keep terminal escape processing in the terminal model. Preserve selectable
text, code ranges, links and fold state. The logical input may mount into
its own editor buffer. It must not make transcript history editable.

Submitting captures the current draft revision and editor context once.
An empty draft is a no-op. A closed session leaves the text intact. The
existing destination handles references, queueing, steering and errors.
Only acknowledge the submitted revision. Text typed while waiting belongs
to the next draft. Remounting the view never submits again.

### Session picker, fleet and mail

```pact
view Sessions(model: Picker) {
  buffer generated key model.workspace {
    column {
      input model.query { on change => filter_sessions(value) }
      for item in model.rows key item.id {
        row {
          indent: item.depth
          selected: item.selected
          text item.title {}
          text item.state { color: item.role }
          text item.unread { visible: item.has_mail }
          on activate => select_session(item.id)
        }
      }
      preview model.selection {}
    }
  }
}
```

The picker model supplies ordered rows, filtering, folded subtrees and
stable selection. A status update cannot reorder the fleet. An async preview
is addressed to both a selected identity and a request generation. Drop a
late response after selection changes. Preserve keyboard navigation when
narrow layouts hide secondary columns.

### Permission and elicitation

```pact
view Ask(request: PendingAsk) {
  buffer generated key request.id {
    column {
      text request.summary {}
      for option in request.options key option.id {
        button option.label {
          enabled: request.open
          on activate => answer(request.id, option.id)
        }
      }
      on dismiss => dismiss(request.id)
    }
  }
}
```

The permission owner supplies the exact choices, scope and label. A label
is never an authorization token. The handler checks the live request,
session, option and policy again. A cancelled or already answered request
cannot be completed twice. A redraw, reload, timeout or unknown event must
never imply consent. Structured questions can reuse the input and choice
controls with a distinct answer contract.

### Graphics and fallback

```pact
view Celebration(effect: Effect) {
  surface overlay {
    when capability.pixels {
      particles effect.preset {
        duration: 1200ms
        seed: effect.seed
      }
    } else {
      text effect.summary { color: success }
    }
  }
}
```

Choose the branch at mount and reevaluate on capability changes. Textual
status remains accessible with graphics off or motion reduced. Use pixels
for decoration without taking over editing or rendering text to an image.
A future graphical frontend would need its own input, shaping, accessibility
and presentation implementation. It is a separate project.

## Extending the language

The test for expressiveness is whether someone outside this project can
invent an interface we didn't anticipate. Imagine a debugger that turns
an existing source buffer into a time machine. It shows execution counts
in the gutter, paints a heat map, scrubs through samples by dragging, and
opens two synchronized splits when the reader selects a time range.

```pact
use trace from "local/trace"

component TraceRow(frame: Frame) {
  row {
    text frame.symbol { color: frame.role }
    trace.sparkline frame.samples { scale: shared }
  }
}

view TimeMachine(file: Source, run: Recording) {
  buffer attached file {
    trace.gutter run.hits { palette: thermal }
    on step_back => seek(run.previous)
  }
  surface overlay {
    trace.timeline run.samples {
      layout: trace.packed
      cursor: run.time
      on scrub => seek(value)
      on select => compare(value)
    }
  }
}
```

The compiler does not know what a profiler is. The local package describes
its input types, events, required capabilities and available renderers.
The host resolves it from an explicitly configured registry. A model or
agent message cannot cause arbitrary packages to load. An extension can
provide a portable implementation and a host-specific fast path.

### Four ways to customize

1. **Restyle and recompose.** Replace any stock view by name for a workspace,
   filetype, agent or window. Publish the expected data and actions of a
   slot such as a tool header. A user can hide it, replace it, or wrap the
   original. Resolve overrides in a documented order, expose the winning
   source and diagnose cycles. Avoid copying a whole theme to change one row.
2. **Compute.** Allow typed expressions, local values, derived collections,
   reusable functions, pattern matches and user-defined layout algorithms.
   Make dependencies visible so unrelated changes can skip evaluation.
   Prototype the pure subset first. Let richer logic live in ordinary Lua
   or Zig while we learn which syntax makes actual views easier to read.
3. **Draw.** Expose measured text runs, cell ranges, vector paths, pixels,
   clipping, transforms and hit regions. A custom painter can produce ordered
   primitive operations or fill a borrowed surface. A custom layout receives
   constraints and measured children, then returns rectangles and navigation
   order. Preserve logical reading order independently of paint order.
4. **Integrate directly.** A trusted host extension may mount an existing Lua
   component, call a Neovim facility without a DSL equivalent, or implement a
   native renderer. Give it explicit access to its target and lifetime.
   Expose the integration as a named, typed element. Don't force every editor
   feature through a central enumeration or a generic string command.

Suppose a user wants color determined by runtime cost, a custom key and a
different layout on narrow screens. This is a direction for later syntax.

```pact
component Cost(call: Call) {
  let hot = call.elapsed > 500ms
  row {
    gap: theme.spacing.small
    text call.title { color: if hot then warn else normal }
    when viewport.columns >= 72 {
      trace.sparkline call.samples { scale: local }
    }
    on inspect => inspect_call(call.id)
  }
}
```

A bindings file could map a chord, pointer click and accessibility action
to the same `inspect` event. The component need not know the user's keyboard.
Allow users to inspect a rendered cell and find its node, source span,
computed style, active overrides, bound data paths and last invalidation.
Redact sensitive values by default.

**Performance is part of the extension contract.** A sparkline repeated
1,000 times must not require 1,000 Lua-to-native calls. Let a renderer
consume visible instances in one batch when ordering allows. Load the
package once, reuse geometry until its inputs change, and measure boundary
cost, layout, paint and submission separately. Arbitrary host callbacks
are observable effects. Cache or reorder only work with a valid contract.

**Portability is optional and explicit.** A Neovim-only view is a legitimate
end product. A portable view declares what each backend must supply. Report
missing features by name and location. Let authors supply fallbacks. A
trusted Lua extension has the power of its host process. Type checking and
an import registry alone do not sandbox it.

**Acceptance test for openness.** Implement the debugger example in a
separate package using a stock compiler. Add a custom painter and a host
action, replace one built-in row, then unload the package. If that requires
a special parser branch, access to private session state or a permanent
core dependency on the debugger, revisit the extension boundary.

## How source becomes a frame

### First grammar

A hand-written recursive descent parser is sufficient for this experiment.
Keep line and column information through lowering. The grammar below
covers the first `Tools` example only. Later examples deliberately explore
syntax beyond it.

```ebnf
document = "view" name "(" name ":" name ")" "{"
             "buffer" "generated" "key" path block "}" ;
block    = "{" { repeat | element } "}" ;
repeat   = "for" name "in" path "key" path block ;
element  = name [path] "{" { property } "}" ;
property = name ":" (path | string | number) ;
path     = name { "." name } ;
```

In this subset names start with an ASCII letter or underscore and continue
with those characters or digits. Reserve the quoted keywords. Strings use
JSON escaping and UTF-8 text. Numbers are decimal. Whitespace separates
tokens. A colon after a name starts a property. Braces delimit scopes.
Reject duplicate properties. Resolve element names against a catalog.
`tool` is one entry in that catalog. Quoted strings stay literal even
when they contain braces, dollar signs or markup.

A path starts at a parameter or a lexically scoped loop variable. A loop's
item is available in its key and body. A key is a stable string or integer,
unique among siblings. Keep the same key across streaming updates and
replay. A row number, title or content hash cannot identify a moving item.
Use composite identities scoped by mount, thread, turn and call. Reject
duplicate keys at runtime with both source and model context.

### Candidate compiler and runtime

```text
trusted source + model schema + element and action signatures
    → lexer → parser → resolve names → type and capability checks
    → typed view plan + source map
model revision + host measurements + previous committed revision
    → evaluate changed bindings → measure → place → paint
    → ordered patch → host checks revision → apply → acknowledge
```

Compare interpreting the typed plan with generating Lua for a trusted
view. Start with the smallest runnable path. A project file supplied by an
untrusted workspace must never implicitly compile and load executable code.
Reuse existing schema and expression machinery under
[`engine/src/schemalang`](../engine/src/schemalang/) where its semantics
fit. Avoid shipping two parsers for the same syntax.

For the first build, give the host one schema. These are proposed projection
types, not existing Lua fields promised by the client.

```text
Thread  { id: Id, turns: List<Turn> }
Turn    { id: Id, tools: List<Call> }
Call    { id: Id, title: Text, status: Status, diffs: List<Diff> }
Diff    { path: Text, old: Text, new: Text }
Status  = Pending | Running | Completed | Failed
```

Define how the adapter handles unsupported states before accepting real
sessions. Never silently drop an unknown event. Example diagnostic for a
misspelled binding in `Tools.pact`:

```text
Tools.pact:6:19  unknown field 'stats' on Call
          status: call.stats
                  ^^^^^^^^^^
Available fields include 'status'. Previous view is still mounted.
```

### One frame in detail

1. The session owner accepts each event in order and publishes a snapshot
   or revisioned changes. The UI may coalesce paints while retaining every
   accepted delta. A stream of 100 tokens must still contain all 100.
2. Capture mount generation, model revision, changed tick, available width
   and each window's follow state before editing. Keep a block ID and an
   offset for readers away from the bottom.
3. Compute a complete candidate patch. A tool title changing need not
   rebuild unrelated turns. A wrap change can move everything below it.
   Measure text in display cells and map back to UTF-8 byte positions at
   the editor boundary. Test tabs, wide glyphs, combining sequences and
   zero-width joins against the actual editor.
4. Reject stale results and failed computations before touching the screen.
   Apply independent line edits in a safe order, restore marks against the
   resulting text and update each window's anchor. If an anchor disappeared,
   resolve to the nearest surviving block using the documented view policy.
5. Acknowledge the revision only after success. Multiple editor calls can
   fail partway through. Rebuild an owned projection from the last coherent
   model when necessary. In a borrowed buffer, remove only owned effects
   and recompute against live text. Never roll back a user's edits.
6. Dispatch actions separately from paint. Never collapse two clicks, tool
   responses or permission decisions into a single event merely because
   they arrived within one frame. Dispose subscriptions and ignore late
   replies after a generation change.

For example, two windows share a buffer. At revision 17 both display tool
`t1`. A is following, B is anchored to the diff. Revision 18 completes
`t1`. Revision 19 adds failed `t2`. One patch from 17 to 19 is legal if
the model consumed both events. A follows `t2`, B retains its diff, and a
late patch targeting 18 is discarded. A permission result in between is
still delivered once.

A bytecode VM, generic virtual DOM, custom allocator, persistent scene graph,
or GPU backend each needs an independent workload to justify its cost.
Start with ordinary records. Preserve a simple path for static views.

## Writing the renderer in Pact

The same source language should express a whole application, a single
editor decoration and the algorithm that paints it. A component author
can start with stock controls, replace their appearance, then go all the
way down to pixel coverage without changing languages. Host calls and raw
pointers stay out of the paint function.

Consider a prompt with a live activity strip. Text remains editable through
Neovim. The strip draws from the same turn revision. Both parts share the
layout, clipping, theme, focus and event model.

```pact
component Prompt(draft: Draft, turn: Turn) {
  column {
    input draft.text {
      on submit => send(turn.thread_id, draft.id)
    }
    when capability.pixels {
      canvas {
        height: 1cell
        paint: Activity(turn.motes)
        on activate => show_activity(turn.id)
      }
    } else {
      text turn.status { on activate => show_activity(turn.id) }
    }
  }
}

paint Activity(motes: List<Mote>) {
  clip bounds {
    for m in motes {
      let fade = 1 - m.fraction
      let head = to_pixels(m.position + vec2(0.5, 0.5))
      let tail = to_pixels(m.position + vec2(0.5, 0.5) - m.velocity * 40ms)
      let color = theme.resolve(m.role)
      glow(head, m.size * (4 + 8 * fade), color, 0.35 * fade)
      line(tail, head, m.size * 1.5, color, 0.5 * fade)
      disc(head, m.size * (0.8 + 1.6 * fade), color, sqrt(fade))
    }
  }
}
```

Here `m.size` is in pixels, position is in cells, velocity is in cells per
second and `to_pixels` accounts for unequal cell width and height. The
viewport supplies the transform. Only the host needs to know the actual
terminal dimensions. Constrain fractions to the interval from zero to one.
The order of translucent marks matters, including between particles.

Even `glow` could be a Pact library definition. This candidate syntax
describes a bounded raster operation with a user-defined falloff.

```pact
paint glow(center: Point, radius: Pixels, color: Color, opacity: Unit) {
  when radius > 0px {
    pixels p in square(center, radius) {
      let coverage = max(0, 1 - distance(p.center, center) / radius)
      over(p, color, opacity * coverage * coverage)
    }
  }
}
```

The renderer intersects the square with the active clip and destination
before iteration. Sample at pixel centers. Define channel order, color space,
alpha representation, rounding and edge inclusion against
[Bitmap](../environment/config/nvim/lua/ui/pixel/Bitmap.lua) before claiming
parity. A painter may read its inputs and blend into its assigned region.
A paint pass cannot send messages, mutate the model or run an editor command.
Make time, randomness, textures and previous-frame inputs explicit. This
lets a compiler fuse loops or cache work when the result stays identical.

A first compiler might lower ordinary view declarations to a typed plan
and use native Zig loops only for hot paint kernels. A simple interpreter
can serve as a reference. The author writes one composition either way.
A useful optimization removes per-pixel language crossings, keeps temporary
buffers reusable, and submits a completed surface with its dirty bounds.
A source-level primitive must not imply a native call per primitive.

### Who owns the screen?

```text
agent events ──→ session model ───────────────────┐
terminal bytes → libghostty-vt → terminal model ──┤
live buffers ──→ editor state ────────────────────┤
                                                 ↓
                                     Pact layout and paint
                                       ↙               ↘
                       text, input, marks              RGBA regions
                             ↓                             ↓
                        Neovim host              Kitty graphics transport
                             ↘                             ↙
                                      terminal display
```

- **libghostty-vt** interprets terminal output into terminal state.
  Use the existing [VT adapter](../environment/config/nvim/lua/core/system/vt/init.lua)
  for tool output. Its [recipe](../environment/recipes/libghostty-vt.yml)
  pins the library. Keep PTY ownership, process input and resize handling
  with the terminal owner. A transcript can render a safe text projection
  or Pact can paint a terminal surface from cells. The library supplies
  state, not a complete GUI. See the [library overview](https://lib.ghostty.org/vt/index.html).
- **Neovim** owns real editor buffers, text input, undo and selections.
  Keep lines selectable and copyable. Decorations should follow the same
  measured anchors as corresponding pixel regions.
- **Kitty graphics** transports and places images. Extend the current
  [graphics adapter](../environment/config/nvim/lua/core/editor/graphics.lua)
  and [Layer](../environment/config/nvim/lua/ui/anim/Layer.lua). The current
  path probes a temporary-file transfer and alternates image IDs. The
  [protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/) also offers
  direct transfers. Test the transport actually selected, including remote
  terminals and multiplexers. Do not assume shared paths or guaranteed
  placement. Bound pending transfers, reclaim abandoned files, delete owned
  images on teardown and keep the text path usable when graphics disappear.
- **Pact** composes layout, drawing order and hit regions. Use a shared
  transform for scroll, clipping, cell geometry and pointer coordinates.
  A click targets the topmost eligible region of the last displayed revision.
  Tool output is untrusted content. Never forward arbitrary control sequences
  into the host graphics channel.

The terminal ultimately presents both streams. A Neovim plugin cannot
guarantee atomic presentation across them or dictate the terminal's font
rasterizer. Keep essential state and input usable even if an image arrives
late. For complete control, explore an external Neovim UI with a compositor
that owns the final framebuffer. Reuse the same Pact vocabulary where the
semantics match, and account for native text, input methods and accessibility
before adopting a new host.

### Neovim first

Push the existing Neovim host as far as actual applications need before
building another frontend. Record a reproducible host limitation before
splitting the project. Choose the cheapest representation per region of a
component. A single test panel can combine all three paths.

| Region | Preferred path | When unavailable |
| --- | --- | --- |
| Filter, failing rows and source links | Editable input, buffer lines, extmarks and mappings | Keep a keyboard-navigable list |
| Live runner output | Decode terminal bytes through libghostty-vt and project styled rows into the buffer | Show plain output and mark reduced terminal fidelity |
| Duration graph | Paint into an RGBA surface, then place it via Kitty graphics | Show a text sparkline and exact values |

Neither a loaded VT library nor a terminal brand proves that images work.
Probe the active connection. The current probe checks temporary-file
transfer. A failed probe can mean that the terminal cannot see the file.
Try another transport only when implemented and tested. Reevaluate after
UI changes. Track successful placement separately from transfer support.

A chart still needs host input routing, hit testing and keyboard navigation.
Painting a font into an image gives visual control over that region but
does not create editable text. Preserve the underlying values for selection,
search, accessibility and agent inspection. Do not infer pixel-accurate
pointer coordinates from cell events.

**Host acceptance test.** Stream a progress line rewritten with carriage
returns and a colored failure while updating the graph. Split the window,
scroll, resize, cover it with a picker and dismiss it. Repeat with pixels
disabled and with the VT library absent. Verify the same failure can be
opened by keyboard, the draft survives, and no stale image covers another
window. Measure actual submission and visible latency on a supported
terminal separately from the headless frame benchmark.

### Split windows, local overrides and ordered batches

A 60-column split and a 100-column split can display the same buffer.
They cannot store different text at the same row. Share logical content.
Paint a width-dependent sparkline locally when supported. If different line
breaks or rows are required, give generated views separate projections of
the same model. Never fork a user's source text to implement a layout.
Recheck geometry and the reader's current scroll intent just before commit.

```pact
override Tool.header(call: Call) {
  row {
    next(call)
    when viewport.columns >= 72 {
      trace.sparkline call.samples {}
    }
  }
}
```

Proposed precedence from strongest to weakest is window, buffer, workspace,
user, package, built-in. Resolve equal-priority ambiguity as a diagnostic.
`next` invokes the next lower definition of the same slot. Omitting it
replaces the slot. Preserve state by logical item and slot across compatible
overrides. On unload, remove the package's effects and restore the previous
definition. Replacing an approval control cannot grant authority.

Benchmark 1,000 interleaved sparklines with clipping and overlapping marks.
Count host crossings separately from ordered drawing operations. Compare
against a simple ordered reference, including hit regions. Record p50 and
p95 with packing, submission and cleanup. A batch can carry many ordered
commands without sorting translucent layers by paint type. Render into a
discardable frame whenever partial writes could escape.

## Interaction and the Neovim event loop

**The user can always keep editing.** While a response streams, a user
can type a new draft, scroll back, select text, dismiss a panel or cancel
a run. None of these should wait for a model reply, animation tick or
graphics probe. A beautiful frame that steals focus is a failed frame.

### One owner for each gesture

Pact declares actions such as `activate`, `submit`, `dismiss` and `inspect`.
The host chooses bindings by mode and focus. Reuse the existing
[keymap owner](../environment/config/nvim/lua/core/editor/keymap.lua) and
[composer](../environment/config/nvim/lua/agent_ui/composer/View.lua).
A component must expose a keyboard route for every pointer action.

| Situation | Required behavior |
| --- | --- |
| Typing, composing text or pasting multiple lines | Neovim edits the input. Observe the resulting text change. Never infer submit from an inserted newline. |
| Completion menu open | Respect its mappings. One Enter must not both accept an item and send a prompt. |
| Escape during editing | Preserve the user's mode transition and bindings. An event consumed by a popup cannot also cancel the turn. |
| New output while reading | Keep selection, cursor and scroll intent local to that window. Resume following only under the established follow policy. |
| Pointer down, then rows move | Capture the logical target and mount generation. Cancel activation if the target is gone or no longer valid. Never redirect to the new occupant of that cell. |
| A live panel opens or finishes | Leave focus alone unless the user requested a transition. On dismissal restore prior focus only if the panel still owns focus and the destination exists. |

An input component binds to a **draft revision**. If revision 8 is sent
and the user types revision 9 before acknowledgement, the acknowledgement
may retire revision 8 only. A late completion cannot clear revision 9,
reopen a closed composer or pull the user back into insert mode.

### Schedule work around the editor

1. Let Neovim own the loop. Handle an action once against the committed
   view and live model. Capture intent immediately. Queue expensive work
   separately. Cancellation invalidates pending work without waiting for
   the next visual frame.
2. Keep fast callbacks short. Capture data and schedule editor work in a
   permitted context. Reuse [Timer](../environment/config/nvim/lua/core/Timer.lua)
   for cancellable timing. See Neovim help `vim.in_fast_event()` and
   `vim.schedule_wrap()`. Scheduling moves work to a later turn of the
   loop. A long synchronous Lua or native call still blocks input there.
3. Keep at most one pending paint per surface. Merge dirty regions, retain
   ordered model events and limit work per turn. If an update arrives
   during paint, mark the surface dirty for another pass. Never recursively
   render from an editor callback. Hidden or clean surfaces need no tick.
4. Recheck mount generation, focus, draft revision, layout and scroll intent
   before applying relevant changes. Avoid rewriting editable buffers from
   snapshots. Release stale work even when a worker cannot be interrupted.
5. Under load, drop decorative frames first. Keep input, cancellation,
   permission responses and text updates usable. Do not synchronously wait
   for terminal capabilities on a keypress. The current graphics probe uses
   `vim.wait`. A live mount should start with text and upgrade after a
   capability result arrives.

### How to tell whether it feels fast

Replay a streaming response while typing, accepting completion, pasting,
switching splits, scrolling and closing a surface. Inject a slow painter and
late agent callbacks. Assert exact draft bytes, action count, mode, focus,
selection and follow state. Check that closing during a queued paint leaves
no writes or subscriptions. Repeat with graphics on and off.

Compare the same recorded trace against the current UI. Measure p50, p95
and worst delay from input to visible feedback, longest uninterrupted
main-loop task, pending paints and time to acknowledge cancellation.
Separate editor commit time from actual terminal presentation. Headless
tests establish ordering and state. Use a real attached UI for perceived
latency. Reject an optimization that improves frame throughput by delaying
keystrokes or changing the outcome of a gesture.

## Live components in agent replies

An agent can answer with a working interface. Ask “Which tests broke?”
and get a live panel in the conversation. The first failures appear while
the suite runs. Select a row to open the source, expand a trace, or pin
the panel beside your code. The same component can be useful in a reply,
a floating panel or a persistent workspace.

```pact
component TestRun(run: TestRunModel) {
  state query = ""
  state expanded: Id? = none
  derive visible = run.failures.filter(f => contains(f.name, query))

  column {
    row {
      text run.label {}
      progress run.completed { total: run.total }
      text run.summary {}
    }
    input query {
      placeholder: "Filter failures"
      on change => query = value
    }
    for failure in visible key failure.id {
      row {
        text failure.name { color: error }
        button "Open" { on activate => reveal(failure.location) }
        button "Trace" {
          on activate => expanded = if expanded == failure.id then none else failure.id
        }
      }
      when expanded == failure.id {
        code failure.trace {}
      }
    }
    when run.finished {
      button "Rerun failed" { on activate => request_rerun(run.id) }
    }
  }
}
```

The agent proposes the view once. The harness owns a live data subscription.
A runner publishes a count and a failure. The row appears in the existing
panel. The user expands it. Further updates leave it expanded. Navigation
and local interaction work without a round trip to the model. Rerun is an
explicit request to the trusted runner, subject to the original permissions.
The model need only reenter the loop if the user asks for analysis or repair.

### Start with the harness we have

[`nvim_mcp/tools/ui.lua`](../environment/config/nvim/lua/nvim_mcp/tools/ui.lua)
already describes component IDs, placeholders and property updates with
`ui_command`. [Surfaces](../environment/config/nvim/lua/surfaces/init.lua)
already register pickers, lists, panels, canvases and scenes.
[Surface](../environment/config/nvim/lua/surfaces/Surface.lua) records the
owner, state and listeners. Keep those identities and the ability to list,
inspect and close surfaces. Inline interactive transcript components,
automatic subscriptions and authoring Pact at runtime are proposed additions.

1. **Use a known component.** A test agent requests the installed TestRun
   view and supplies a permitted run reference. Prefer this short path
   when it fits. Render a text summary in clients without live views.
2. **Compose on demand.** A curated review agent combines the test feed
   with the current diff and a coverage plot. The host supplies a manifest
   of data shapes, components, actions and limits available to that session.
   Validate the source, show source-located diagnostics and retain the last
   good component if an edit fails.
3. **Keep it live.** Address a mount by session, message and component ID.
   Give every remount a generation. Accept only newer revisions for that
   generation. On a missing delta request a snapshot. Batch display updates,
   preserve selection by ID and never regenerate the template per token.
4. **Give the user control.** Provide host-owned controls for provenance,
   inspect source, pause, pin, dismiss and save. A pinned instance transfers
   its lifetime explicitly. Saving stores source and input requirements,
   never live authority, secrets or opaque handles. Reopening history shows
   the last safe snapshot with a timestamp until a source is reconnected.
5. **End cleanly.** On session cancellation or dismissal stop subscriptions,
   timers and pending paints. Ignore late events. Closing a progress view
   does not implicitly cancel the job. A missing producer leaves a readable
   final or disconnected state.

### Open language, explicit trust

The same language can have different execution rights. A local author can
install a reviewed native painter. An agent can use that painter through its
published contract without permission to load native code. Start generated
views with a bounded interpreter over validated plans. Never evaluate
generated Lua, shell commands or native libraries as a side effect of
displaying a message. Compile trusted packages separately.

Keep identity, origin and approval prompts in host-owned chrome. A component
cannot impersonate a trusted permission dialog. Distinguish real user input
from programmatic `ui_command` events. Neither a synthetic activation nor
a replay constitutes user approval. Recheck actor, target, revision and
capability on action dispatch. Restrict the data projection before it
enters a view, including what other agents can read from a surface.

Bound source size, nesting, iteration work, pixels, subscriptions and pending
updates per owner. A view over budget should yield or degrade to a text
summary. Record which limit was reached. Test concurrent agents with the
same local component ID, an out-of-order result, a forged approval click,
a closed session and a stale rerun button. No cross-session state or
unintended action may survive those cases.

**First live-component proof.** Run a deterministic fake suite through
`running → one failure → finished`. Deliver each event twice, expand the
failure midway, then close and replay the conversation. Require one failure
row, preserved expansion while mounted, no duplicate rerun, no new model
request and no retained listener. Compare an existing panel implementation
with the Pact version before adding any new protocol method.

## Map the existing application before replacing it

Paths in this table are relative to [the Lua tree](../environment/config/nvim/lua/).
Preserve the [client boundary](../environment/config/nvim/lua/agent_ui/client/README.md).
Views ask the client for data and actions. They do not reach into session
internals to reconstruct policy.

| Experience | Current owner or starting point | Contract to carry forward |
| --- | --- | --- |
| Open, resume, fork and switch threads | `agent_ui/client/init.lua`, `agent_ui/session/Session.lua` | Stable session identity, cancellable work, recoverable drafts |
| Prompt, references and history | `agent_ui/composer/PromptDestination.lua`, `agent_ui/composer/Store.lua` | Capture context only on submit, retain rejected text |
| Steering, queue and cancellation | `agent_ui/session/queue/` | Keep scheduling decisions out of paint and event replay |
| Streaming transcript | `agent_ui/transcript/model/TurnBuilder.lua`, `agent_ui/transcript/model/BlockBuilder.lua` | Preserve event order and one projection per logical call |
| Editing rendered lines | `agent_ui/transcript/view/Document.lua` | Preserve range mapping, decoration and hit testing |
| Reading, selection, folds and plans | `agent_ui/transcript/view/Following.lua`, `agent_ui/transcript/view/TranscriptView.lua` | Preserve each window's intent through edits and replay |
| Status, usage, activity | `agent_ui/transcript/status_line/`, `ui/clock.lua` | Share clocks, stop hidden work, support text-only themes |
| Picker, threads and mail | `agent_ui/picker/`, `agent_ui/fleet/` | Stable order, scoped messages and capability narrowing |
| Questions and permission | `agent_ui/asks/`, `agent_ui/session/gates/` | Resolve once, preserve refusal and cancellation |
| Review, jump and revert | `agent_ui/edits/`, `agent_ui/transcript/view/edits.lua` | Preserve attribution and distinguish a preview from a write |
| Panels, overlays and selection | `surfaces/`, `ui/layout/`, `ui/View.lua` | Maintain focus, selection, disposal and fallback behavior |
| Agent tools and automation | `nvim_mcp/tools/ui.lua`, `nvim_mcp/server.lua` | Expose a semantic tree and actions without trusting simulated input |
| Local and external agents | `agent/run/`, `agent/providers/`, `agent/acp/`, `agent_ui/servers/` | Keep protocol handling, model execution, persistence and retries independent of views |

Test a complete workflow across these boundaries. Start a session, compose
with selected context, stream a response, delegate work, decline a request,
review changes, interrupt, switch threads and resume after reopening.
Compare the resulting history, pending work, edits, selection and available
actions with the current app. Matching screenshots alone is insufficient.

The [Zig CLI](../engine/src/router.zig) still owns installation, recipes,
links, configuration, lockfiles and artifact export. Pact could present a
recipe preview, lock drift or export plan using typed results. Applying a
plan remains an explicit command with the original validation. A future
CLI port should replay the existing [integration tests](../engine/tests/test.sh)
against both binaries, including exit codes and filesystem effects.
Neither a CLI rewrite nor an external GUI is a prerequisite for Pact.

## Verification responsibilities

| Boundary | Evidence required |
| --- | --- |
| Pact frontend | Source locations, valid names, element signatures, binding types, representable keys, action arguments and capability requirements |
| Optional verification backend | Compile an accepted example and reject an intentionally invalid one for each claimed type, ownership or effect guarantee. Record compiler version and flags. |
| Runtime | Check actual key uniqueness, lengths, bounds, revision freshness, resource budgets and mount lifetime |
| Native interface | Confirm generated header and layout, ownership, permitted ranges, thread rules, trap reporting, recovery and no use after release |
| Host | Verify live permissions, input provenance, window validity, editing semantics, focus and cleanup under failure |
| Product | Compare behavior, readability, frame time and maintenance cost with the current implementation |

Treat each guarantee as a claim requiring evidence. The pilot showed that
a native assertion can trap. It did not prove a program correct. Static
checks cannot establish what a user intended, whether an editor handle is
still live, or whether a frame will meet a latency budget. Document which
invariants the selected compiler actually checks. Keep runtime checks at
boundaries where those invariants can be invalidated.

## Experiment record

These were isolated macOS arm64 experiments with Blood 0.0.25 and Neovim
LuaJIT. They used hand-written Blood, generated C headers and temporary
shared libraries. The prototypes and timings are historical evidence,
not a packaged backend or proof of Pact performance. Rebuild from source
before relying on them. No production dependency was introduced.

| Experiment | Observed result | Decision |
| --- | --- | --- |
| Camera coordinate sampling | 360 reference cases and 60,858 more comparisons matched. 351 editor cursor positions matched. A simulated cursor update took about 23 ns in Lua and 312 ns through the adapter. | Keep the direct Lua implementation. |
| Ordered camera updates | Starting at width 10, halfway to 20 gives 15. A second actor then starts at 15 and rounds halfway to 30 up to 23. Reading both origins at frame start gives 20 instead. | Preserve dependency order even when batching. |
| Particle painting | 1,102 comparisons across five seeded presets matched RGBA bytes and dirty bounds, including clipped and prepainted surfaces. Headless frame speedups ranged from 2.02× to 2.26×. | Worth exploring as a Pact painter. No production adoption yet. |
| Failure injection | Returning an error from an actor without raising allowed a partial frame to flush. Raising inside the stage's protected draw prevented submission. | Consume every failure before presentation. A trap cannot undo previous writes. |

To repeat the camera baseline, run the following from
`environment/config/nvim` when the pilot script is present.

```sh
nvim -u NONE -i NONE --headless -l scripts/camera_samples.lua > /tmp/pact-camera.jsonl
make test-file FILE=lua/ui/anim/
```

Freeze the reference before swapping implementations. Check signed results
before editor setters, including negative overshoot, half ties and zero
duration. Distinguish a legitimate zero result from a trap and verify the
next call succeeds. Do not assume Camera and Tween have identical timing.

For particles, use seed 743, an 80×24 grid, 640×384 RGBA, and 33 ms steps.
Exercise confetti, fireworks, sparks, rain and snow. Compare every frame with
[Particles](../environment/config/nvim/lua/ui/anim/Particles.lua) and test
overlapping colors, clipping, empty input and invalid buffer lengths.
The measured frame time included simulation, packing, rasterization, clearing
and cropping. It excluded terminal I/O and presentation. The biggest measured
saving was under half a millisecond per frame. Include transport, p95 latency,
peak memory and resource cleanup in the next adoption decision.

## First build

**Question:** Can editing a Pact file change an actual transcript safely
with less effort than editing the equivalent Lua?

1. **Freeze the reference.** Start from the repeated diff and update-only
   failure in [view_spec.lua](../environment/config/nvim/lua/agent_ui/transcript/view_spec.lua).
   Feed a plan, call `t1`, its completed update with the same diff, then an
   update-only failed `t2`. Record the tool rows after each event using the
   existing model. Include a clean rebuild from history.
2. **Build the smallest compiler.** Parse the `Tools` example, retain source
   spans and resolve fields against the proposed schema. Accept an arbitrary
   title binding. Change that binding and prove output changes. Misspell it
   and require a diagnostic at the right path, line and column. Reject
   duplicate keys in a second input. Hard-coded fixture output fails.
3. **Render once without an editor.** Emit ordered rows, stable keys,
   byte ranges and style roles. Compare exact tool text and diff contents
   with the reference. Test a second session using the same call IDs.
4. **Mount in headless Neovim.** Reuse the existing document and following
   owners. Open two windows, scroll one up, stream an update and resize
   the other before commit. Verify one diff, a visible failed call, stable
   reader position and correct tail follow. Check wipe and reopen. Inject
   a compile failure and a stale result. Neither may modify the live view.
5. **Compare implementations.** Measure handwritten Lua against Lua
   generated from typed Pact IR, including editor updates. Defer native kernels
   until profiling identifies a candidate. Compare results and cost
   through the actual binding. Keep a native
   operation only if it buys a measured capability, safety property or
   material improvement worth its deployment and debugging costs.
6. **Challenge the design.** Have someone implement one independent view
   without modifying the compiler. Count new concepts and integration
   code as well as timings. If every view needs bespoke runtime branches,
   revise the vocabulary before porting more features.

### Continue in independently reversible slices

Follow the [implementation roadmap](pact/roadmap.md) after the first build.
As a final check, implement [the debugger extension](#extending-the-language)
outside the compiler. Review the design if it needs a dedicated grammar branch.

Use the smallest relevant checks during development. Before proposing a
production switch, run the complete affected suites from their own roots.

```sh
cd environment/config/nvim
make test-file FILE=lua/agent_ui/transcript/view_spec.lua
make sim
make look
make check
make architecture
make quality
```

```sh
cd engine
zig fmt --check src tests build.zig
zig build test
zig build architecture
```

For every handoff record the revision, runnable commands, fixture inputs,
compiler and target, observed differences, remaining risks, decision and
next experiment. Follow [tin-engineering](../environment/config/tin/skills/tin/engineering.yml).
Challenge your own additions. Prefer an existing owner over another adapter.
Move examples into executable fixtures as soon as the corresponding language
feature exists. Update this document when evidence changes the design.
