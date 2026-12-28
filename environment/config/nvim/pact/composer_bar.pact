use { KeyHint, StyledSpan } from "./primitives.pact"

model ComposerHint {
  id: Id
  shortcut: Text
  label: Text
}

model ChipBarModel {
  id: Id
  chips: List<StyledSpan>
}

model ComposerBarModel {
  id: Id
  has_session: Bool
  session_label: Text
  has_mode: Bool
  mode_label: Text
  chips: List<StyledSpan>
  has_queue: Bool
  queue_label: Text
  has_external: Bool
  has_answering: Bool
  answering_label: Text
  has_waiting: Bool
  waiting_label: Text
  has_spacer: Bool
  hints: List<ComposerHint>
}

port ChipBarPort {
  in model: ChipBarModel
}

port ComposerBarPort {
  in model: ComposerBarModel
}

export view ChipBar(bar: ChipBarPort) {
  <buffer mode="generated" key={bar.model.id}>
    <g direction="row" gap={0}>
      for chip in bar.model.chips key chip.id {
        <text fill={chip.hl}>{chip.text}</text>
      }
    </g>
  </buffer>
}

export view ComposerBar(bar: ComposerBarPort) {
  <buffer mode="generated" key={bar.model.id}>
    <g direction="row" gap={0}>
      when bar.model.has_session {
        <text fill="UiTitle">{bar.model.session_label}</text>
      }
      when bar.model.has_mode {
        <text fill="UiAccent">{bar.model.mode_label}</text>
      }
      for chip in bar.model.chips key chip.id {
        <text fill={chip.hl}>{chip.text}</text>
      }
      when bar.model.has_queue {
        <text fill="UiMuted">{bar.model.queue_label}</text>
      }
      when bar.model.has_external {
        <text fill="UiWarn">{"⇄ also driven elsewhere: sending forks it "}</text>
      }
      when bar.model.has_answering {
        <text fill="UiWarn">{bar.model.answering_label}</text>
      } else {
        when bar.model.has_waiting {
          <text fill="UiWarn">{bar.model.waiting_label}</text>
        }
      }
      when bar.model.has_spacer {
        <text>{" "}</text>
      }
      for hint in bar.model.hints key hint.id {
        <KeyHint shortcut={hint.shortcut} label={hint.label} />
      }
    </g>
  </buffer>
}
