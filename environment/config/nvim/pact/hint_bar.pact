use { KeyHint } from "./primitives.pact"

model HintEntry {
  id: Id
  has_gap: Bool
  shortcut: Text
  label: Text
}

model HintBarModel {
  id: Id
  gap_text: Text
  trailing_space: Bool
  hints: List<HintEntry>
}

port HintBarPort {
  in model: HintBarModel
}

export view HintBar(bar: HintBarPort) {
  <buffer mode="generated" key={bar.model.id}>
    <g direction="row" gap={0}>
      <text fill="UiMuted">{" "}</text>
      for item in bar.model.hints key item.id {
        when item.has_gap {
          <text fill="UiMuted">{bar.model.gap_text}</text>
        }
        <KeyHint shortcut={item.shortcut} label={item.label} />
      }
      when bar.model.trailing_space {
        <text fill="UiMuted">{" "}</text>
      }
    </g>
  </buffer>
}
