use { KeyHint } from "./primitives.pact"

model ContextRing {
  glyph: Text
  hl: Text
}

model WinbarContextData {
  percent: Number
  group: Text
  ring: ContextRing?
}

model WinbarStatusData {
  target_prefix: Text?
  external: Bool
  state_kind: "running" | "closed" | "idle"
  state_icon: Text
  state_icon_hl: Text
  agents_text: Text?
  waiting: Bool
  turns_text: Text?
  auto_edits: Bool
  mode_text: Text?
  model_text: Text?
  context: WinbarContextData?
  cost_text: Text?
}

export component ContextReadout(context: WinbarContextData) {
  when let ring = context.ring {
    <tspan fill={context.group}>{"  "}</tspan>
    <tspan fill={ring.hl}>{ring.glyph}</tspan>
    <tspan fill={context.group}>{format(" %d%%", context.percent)}</tspan>
  } else {
    <tspan fill={context.group}>{format("  ctx %d%%", context.percent)}</tspan>
  }
}

export view WinbarHints(write_key: Text, sessions_key: Text, help_key: Text) {
  <svg>
    <text>
      <KeyHint shortcut={write_key} label="write to this session   " />
      <KeyHint shortcut={sessions_key} label="sessions   " />
      <KeyHint shortcut={help_key} label="keys" />
    </text>
  </svg>
}

export view WinbarSticky(head: Text, body: Text) {
  <svg>
    <text>
      <tspan fill="UiPromptBar">{head}</tspan>
      <tspan fill="UiMuted">{body}</tspan>
    </text>
  </svg>
}

export view WinbarContext(context: WinbarContextData) {
  <svg>
    <text>
      <ContextReadout context={context} />
    </text>
  </svg>
}

export view WinbarStatus(status: WinbarStatusData) {
  <svg>
    <text>
      when let prefix = status.target_prefix {
        <tspan fill="UiAccent">{prefix}</tspan>
      }
      when status.external {
        <tspan fill="UiWarn">{"⇄ external  "}</tspan>
      }
      when status.state_kind == "running" {
        <tspan fill={status.state_icon_hl}>{status.state_icon}</tspan>
        <tspan fill="UiAccent">{"running"}</tspan>
      } else {
        when status.state_kind == "closed" {
          <tspan fill={status.state_icon_hl}>{format("%sclosed", status.state_icon)}</tspan>
        } else {
          <tspan fill={status.state_icon_hl}>{format("%sidle", status.state_icon)}</tspan>
        }
      }
      when let agents = status.agents_text {
        <tspan fill="UiAccent">{agents}</tspan>
      }
      when status.waiting {
        <tspan fill="UiWarn">{"  waiting for you"}</tspan>
      }
      when let turns = status.turns_text {
        <tspan fill="UiMuted">{format("  %s", turns)}</tspan>
      }
      when status.auto_edits {
        <tspan fill="UiMuted">{"  edits unasked"}</tspan>
      }
      when let mode = status.mode_text {
        <tspan fill="UiAccent">{format("  %s", mode)}</tspan>
      }
      when let model_name = status.model_text {
        <tspan fill="UiMuted">{format("  %s", model_name)}</tspan>
      }
      when let ctx = status.context {
        <ContextReadout context={ctx} />
      }
      when let cost = status.cost_text {
        <tspan fill="UiMuted">{cost}</tspan>
      }
      <tspan>{" "}</tspan>
    </text>
  </svg>
}
