use { LineRow, KeyValueRow } from "./primitives.pact"

model DetailField {
  id: Id
  label: Text
  value: Text
  has_tone: Bool
  tone: Text
}

model PickerDetailModel {
  id: Id
  has_title: Bool
  title: Text
  paragraphs: List<LineRow>
  fields: List<DetailField>
  has_warning: Bool
  warning: Text
  has_empty: Bool
  empty_text: Text
}

port PickerDetailPort {
  in model: PickerDetailModel
}

export view PickerDetail(detail: PickerDetailPort) {
  <buffer mode="generated" key={detail.model.id}>
    <g direction="column" gap={0}>
      when detail.model.has_title {
        <text fill="UiTitle">{detail.model.title}</text>
      }
      for paragraph in detail.model.paragraphs key paragraph.id {
        <text fill="UiMuted">{paragraph.line}</text>
      }
      for item in detail.model.fields key item.id {
        <KeyValueRow
          label={item.label}
          value={item.value}
          has_tone={item.has_tone}
          tone={item.tone}
        />
      }
      when detail.model.has_warning {
        <text fill="UiWarn">{detail.model.warning}</text>
      }
      when detail.model.has_empty {
        <text fill="UiMuted">{detail.model.empty_text}</text>
      }
    </g>
  </buffer>
}
