# Design system

One look across the agent_ui: flat, quiet, and guided by colour and spacing.
Motion is colour: highlights shimmer, breathe and pulse; nothing moves the text.
Every colour, timing, density, layer and glyph comes from this folder. Modules
above it (`ui/`, `agent_ui/`, `surfaces/`) compose these tokens and never invent
their own values. `ui/design/usage_spec.lua` fails the build when they do.

```lua
local design = require('ui.design')

design.layer.of('effect')
design.static.density('whisper')
design.motion.DURATION.slow
design.glyph.join({ 'claude', '12s' })
design.color.source('text.muted')
```

## Principles

- **One state, one look.** A state draws the same way everywhere it appears.
- **Signal over decoration.** Lines and bars mark structure, not ornament.
  Prefer space and tint to borders.
- **Quiet motion is the transcript and picker language.** Text appears
  immediately, new suffixes fade, completions pulse and cards collapse. Do not
  add random glyph noise to either surface; the static helpers below are
  low-level utilities.
- **Never draw over text.** Effects change highlights only, so Visual, Search
  and CursorLine always show through. Virtual text keeps its own text and only
  changes its groups; buffer text gets range highlights. The agent_ui places no
  `overlay` text except the still glyphs and pixel placeholders allowed in
  `usage_spec.lua`.
- **Animate by moving extmarks, never by redefining groups.** Every ramp group
  is defined once in `ui/hl.lua`, and again on ColorScheme. Nothing on a timer
  calls `nvim_set_hl`; a frame picks another group and the owner moves its
  extmark, which redraws only that line.
- **Animation never changes line count or window size.** Rows are reserved
  before motion starts.
- **One clock, one redraw per frame.** Everything that moves subscribes to
  `editor/ui/clock.vex` at `frame` or `step` rate. Subscribers are phase-aligned, so a
  frame's updates land in one callback, and a hidden view does not tick.
- **Pixel animations loop over a fixed frame set.** Each frame is baked and
  uploaded once, then shown by its own group. Ghostty flashes the screen on
  every image upload, so a frame is never uploaded twice.
- **Reduced motion is first class.** Every effect holds still, or falls back to
  its rest frame, when `motion.reduced` is set.
- **Degrade to text.** Pixel components fall back to glyphs when the terminal
  cannot draw images.

## Tokens

### Colour (`color.lua`)

Semantic roles named after Zed's theme schema. Each role points at a group from
the colour scheme the user runs, so the agent_ui follows their theme.

| Role                                      | Source         | Ui groups                                   |
| ----------------------------------------- | -------------- | ------------------------------------------- |
| `text`                                    | Normal         | UiMarkdownTableCell                         |
| `text.muted`                              | Comment        | UiMuted, UiMarkdownQuote                    |
| `text.accent`                             | Special        | UiAccent, UiMarkdownBullet                  |
| `text.title`                              | Title          | UiTitle                                     |
| `text.path`                               | Directory      | UiPath                                      |
| `text.link`                               | Underlined     | UiMarkdownLink                              |
| `surface.background`                      | NormalFloat    | UiNormal                                    |
| `element.selected`                        | CursorLine     | UiSelected                                  |
| `border`                                  | FloatBorder    | UiBorder                                    |
| `success` `error` `warning` `info` `hint` | Diagnostic\*   | UiToolDone, UiError, UiWarn, UiInfo, UiHint |
| `created` `deleted`                       | Added, Removed | UiAdded, UiRemoved                          |

Derived colours mix the text colour into the background by a named strength
(`color.MIX`): `surface` 0.05, `elevated` 0.09, `tint` 0.1, `code` 0.12,
`selected` 0.14, `border` 0.16, `flash` 0.24, `rule` 0.3, `fade` 0.45,
`glint` 0.6, `thought` 0.62. Any role colour below a 3:1 contrast ratio
(`color.CONTRAST`, WCAG large text) is lifted toward the text until it reads.
A selection whose background sits below 1.25:1 against the background
(`color.SELECTED_CONTRAST`) is drawn at `selected` strength instead, so the
selected row stands out from the raised surfaces.

Text sits on more than the Normal background: floats use NormalFloat, and the
pixel surfaces blend Normal with its text. A mid-tone colour can clear the two
extremes and still vanish on a shade between them, so a lift steps until every
surface clears the minimum and settles for the best step if none can.

A border draws its line in the border colour and takes its background from the
window it frames. Inheriting FloatBorder's background would leave a strip of
another theme colour inside a float whose fill is the surface.

Ramps (`color.RAMP`) are the steps colour motion moves through. Each is defined
once per colour scheme in `ui/hl.lua`.

| Ramp      | Steps | Groups                | Runs                                              |
| --------- | ----- | --------------------- | ------------------------------------------------- |
| `shimmer` | 9     | `UiShimmer<Tone>1..9` | `text.muted` to the tone and back, across a band  |
| `breath`  | 8     | `UiBreath<Tone>1..8`  | a tone from full to 0.45 of itself and back       |
| `pulse`   | 16    | `UiFlash<Tone>1..16`  | a tone tint on the background, fading to the rest |
| `tint`    | 8     | `UiSelectedEase1..8`  | the background toward `element.selected`          |
| `fade`    | 10    | `UiFade1..10`         | faded text toward full foreground                 |

Tones are `Accent`, `Warn`, `Error`, `Info`. `shimmer` and `breath` also have
`Thought`. The running circle uses `UiBreathRunning1..8`, which blends
`UiToolDone` (the theme's `DiagnosticOk`) with `UiMuted` (the theme's `Comment`).
Both groups can be customized through the agent_ui theme's `highlights` setting.

The shimmer band is one ramp step per cell, and it advances one cell per clock
step. A sweep therefore glides evenly instead of stalling or double-stepping
between frames, and it never leaves a hard edge: the first and last steps match
the base colour.

### Motion (`motion.lua`)

| Token                 | Value     | Used for                                                      |
| --------------------- | --------- | ------------------------------------------------------------- |
| `STEP_MS`             | 100       | the step rate of `editor/ui/clock.vex`: loaders, ramps, views |
| `FRAME_MS`            | 16        | the frame rate of `editor/ui/clock.vex`: transient effects    |
| `LOOP_STEPS`          | 24        | the steps a looping glyph animation repeats over              |
| `PERIOD.load`         | 1200      | one turn of the loading ring (12 baked frames)                |
| `PERIOD.breath`       | 2400      | one breath: running circle, rail, ramp                        |
| `PERIOD.shimmer`      | 1600      | one sweep of the `shimmer` band, a seven-cell word            |
| `DURATION.fast`       | 150       | text fade-in, toast in, label crossfade, selection            |
| `DURATION.moderate`   | 250       | toast out, listing floor                                      |
| `DURATION.slow`       | 450       | finish pulse, closing card, loader finish                     |
| `DURATION.deliberate` | 800       | recent-failure window                                         |
| `EASING.standard`     | out_cubic | most transitions                                              |
| `EASING.emphasized`   | in_out    | squashes and collapses                                        |

### Static (`static.lua`, low-level helpers)

Four density presets (`whisper` 0.3, `light` 0.45, `medium` 0.6, `heavy` 0.85)
and reseeding helpers for text noise. Neither the transcript nor the session
picker uses them. Transient static reseeds every frame (`static.seed(now)`);
ambient static reseeds every step (`static.seed(now, true)`).

Pixel loaders draw from a frame index, never from time: a breathing running
circle, a loading spinner, a breathing rail and a still waiting mark. Each
animated kind declares its frame count and period; every frame lasts a whole
number of steps, so it changes exactly on a clock step. A tile bakes all of an
animation's frames on first use, each into its own image and its own group, and
a released tile keeps showing its last frame.

### Layers (`layer.lua`)

Extmark priorities, lowest first. Draw at a named layer, never a number.

`gutter` 10, `decoration` 20, `surface` 50, `body` 90, `highlight` 100,
`output` 120, `link` 190, `syntax` 200, `line` 250, `mark` 300, `emphasis` 350,
`effect` 400, `animation` 4000.

Static overlays always sit on `effect`, so no effect can be hidden by text
styling.

### Glyphs (`glyph.lua`)

| Group         | Glyphs                                                                                                                   |
| ------------- | ------------------------------------------------------------------------------------------------------------------------ |
| `STATUS`      | done ✓, failed ✗, pending ○, partial ◐, running ⠶, attention ◆, selected ◉, current ●, more ⋯, info ℹ, hint ◇, warning ! |
| `TREE`        | gutter │, branch ├, branch_end └                                                                                         |
| `LINE`        | rule ─, heavy ━, dashed ┄, dotted ┈, rail ▎, bar │                                                                       |
| `BOX`, `GRID` | rounded card corners, square table borders                                                                               |
| `SEPARATOR`   | `·`, joined with `glyph.join(parts)`                                                                                     |

## Components

| Component              | Where                                     | Notes                                                                                 |
| ---------------------- | ----------------------------------------- | ------------------------------------------------------------------------------------- |
| Loader                 | `ui/pixel/indicators.lua`, `theme.loader` | breathing running and thinking circles, still waiting mark, loading ring, idle, rail  |
| Shimmer                | `ui/shimmer.lua`, `theme.shimmer`         | a band about six cells wide sweeping a label; chunks, or range marks over buffer text |
| Breath                 | `ui/breath.lua`, `theme.breath`           | the `breath` group for the current step                                               |
| Clock                  | `editor/ui/clock.vex`                     | one timer, `frame` and `step` subscribers, hidden ones skipped                        |
| Static                 | `ui/pixel/static.lua`                     | blocks and noise for pixels                                                           |
| Surface                | `ui/pixel/surface.lua`                    | elevations `surface`, `raised`, `modal`                                               |
| Ring, Badge, Card, Bar | `ui/pixel/components/`                    | catalog components for `ui_draw`                                                      |

## Patterns

| State          | Indicator                                             | Colour motion                                                   |
| -------------- | ----------------------------------------------------- | --------------------------------------------------------------- |
| running        | breathing filled circle (8 baked steps), `●` fallback | cycles between themed success and muted; shimmer over "working" |
| thinking       | elapsed seconds, no spinner                           | shimmer over "Thinking"                                         |
| tool running   | loading spinner                                       | shimmer over the tool's verb; completed icon on finish          |
| waiting on you | still attention mark in `warning`                     | the card rail and "waiting for you" breathe in `warning`        |
| loading        | loading ring                                          | shimmer over "loading" (replay line, picker title)              |
| done / failed  | completed / failed icon                               | the line pulse; the plan panel pulse keeps the text fg          |
| idle           | none                                                  | none                                                            |

| Moment                  | Transition                                                                   |
| ----------------------- | ---------------------------------------------------------------------------- |
| a view opens a session  | content appears immediately                                                  |
| text streams in         | the appended suffix fades over `DURATION.fast`, first frame in the same tick |
| a tool or turn finishes | a tint pulse clears over `DURATION.slow`                                     |
| something fails         | an `error` tint pulse                                                        |
| work turns to waiting   | the label crossfades through `UiFade1..6` over `DURATION.fast`               |
| a card closes           | flash, squash to a line, a dot                                               |
| the selection moves     | the row background eases through `tint` over `DURATION.fast`                 |

## Adding to the system

1. Need a value? Use a token. If none fits, add it here first and say what it is
   for in the tables above.
2. Need a new look for a state? Reuse the state's existing look. A new state
   gets a row in Patterns before it gets code.
3. Need motion? Pick a ramp and move an extmark through it on the clock. Never
   define a group on a timer, never draw text over text.
4. Run `make test`; `usage_spec.lua` names any raw priority, density, separator,
   glyph, overlay or run-time highlight that slipped in. `make bench` reports
   kitty uploads and `nvim_set_hl` calls a second while a reply streams; both
   are 0 after the first loop.
