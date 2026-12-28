use { LineRow } from "./primitives.pact"

model NotifierToastModel {
  id: Id
  icon: Text
  head: Text
  has_count: Bool
  count: Number
  hl: Text
  indent: Text
  body: List<LineRow>
}

port NotifierToastPort {
  in model: NotifierToastModel
}

export view NotifierToast(toast: NotifierToastPort) {
  <buffer mode="generated" key={toast.model.id}>
    <g direction="column" gap={0}>
      <g direction="row" gap={0}>
        <text>{" "}</text>
        when toast.model.has_count {
          <text fill={toast.model.hl}>{format("%s  %s  ×%d", toast.model.icon, toast.model.head, toast.model.count)}</text>
        } else {
          <text fill={toast.model.hl}>{format("%s  %s", toast.model.icon, toast.model.head)}</text>
        }
      </g>
      for row in toast.model.body key row.id {
        <text>{format("%s%s", toast.model.indent, row.line)}</text>
      }
    </g>
  </buffer>
}
