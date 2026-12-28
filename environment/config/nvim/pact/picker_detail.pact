use { LineRow, KeyValueRow } from "./primitives.pact"

model DetailField {
  id: Id
  label: Text
  value: Text
  tone: Text?
}

model PickerDetailModel {
  id: Id
  title: Text?
  paragraphs: List<LineRow>
  fields: List<DetailField>
  warning: Text?
  empty_text: Text?
}

port PickerDetailPort {
  in model: PickerDetailModel
}

export view PickerDetail(detail: PickerDetailPort) {
  <buffer mode="generated" key={detail.model.id}>
    <g direction="column" gap={0}>
      when let title = detail.model.title {
        <text fill="UiTitle">{title}</text>
      }
      for paragraph in detail.model.paragraphs key paragraph.id {
        <text fill="UiMuted">{paragraph.line}</text>
      }
      for item in detail.model.fields key item.id {
        <KeyValueRow label={item.label} value={item.value} tone={item.tone} />
      }
      when let warning = detail.model.warning {
        <text fill="UiWarn">{warning}</text>
      }
      when let empty_text = detail.model.empty_text {
        <text fill="UiMuted">{empty_text}</text>
      }
    </g>
  </buffer>
}
