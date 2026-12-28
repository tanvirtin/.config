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
  session_label: Text?
  mode_label: Text?
  chips: List<StyledSpan>
  queue_label: Text?
  has_external: Bool
  answering_label: Text?
  waiting_label: Text?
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
      when let session_label = bar.model.session_label {
        <text fill="UiTitle">{session_label}</text>
      }
      when let mode_label = bar.model.mode_label {
        <text fill="UiAccent">{mode_label}</text>
      }
      for chip in bar.model.chips key chip.id {
        <text fill={chip.hl}>{chip.text}</text>
      }
      when let queue_label = bar.model.queue_label {
        <text fill="UiMuted">{queue_label}</text>
      }
      when bar.model.has_external {
        <text fill="UiWarn">{"⇄ also driven elsewhere: sending forks it "}</text>
      }
      when let answering_label = bar.model.answering_label {
        <text fill="UiWarn">{answering_label}</text>
      } else {
        when let waiting_label = bar.model.waiting_label {
          <text fill="UiWarn">{waiting_label}</text>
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
