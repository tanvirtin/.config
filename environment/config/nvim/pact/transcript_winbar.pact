use { KeyHint, StyledSpan } from "./primitives.pact"

model WinbarHintsModel {
  id: Id
  write_key: Text
  sessions_key: Text
  help_key: Text
}

model WinbarStickyModel {
  id: Id
  head: Text
  body: Text
}

model WinbarStatusModel {
  id: Id
  spans: List<StyledSpan>
}

port WinbarHintsPort {
  in model: WinbarHintsModel
}

port WinbarStickyPort {
  in model: WinbarStickyModel
}

port WinbarStatusPort {
  in model: WinbarStatusModel
}

export view WinbarHints(bar: WinbarHintsPort) {
  <buffer mode="generated" key={bar.model.id}>
    <g direction="row" gap={0}>
      <KeyHint shortcut={bar.model.write_key} label="write to this session   " />
      <KeyHint shortcut={bar.model.sessions_key} label="sessions   " />
      <KeyHint shortcut={bar.model.help_key} label="keys" />
    </g>
  </buffer>
}

export view WinbarSticky(bar: WinbarStickyPort) {
  <buffer mode="generated" key={bar.model.id}>
    <g direction="row" gap={0}>
      <text fill="UiPromptBar">{bar.model.head}</text>
      <text fill="UiMuted">{bar.model.body}</text>
    </g>
  </buffer>
}

export view WinbarStatus(bar: WinbarStatusPort) {
  <buffer mode="generated" key={bar.model.id}>
    <g direction="row" gap={0}>
      for span in bar.model.spans key span.id {
        when span.has_hl {
          <text fill={span.hl}>{span.text}</text>
        } else {
          <text>{span.text}</text>
        }
      }
    </g>
  </buffer>
}
