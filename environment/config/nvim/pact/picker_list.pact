use { StyledSpan, StyledSpans } from "./primitives.pact"

model PickerListItem {
  id: Id
  row_index: Number
  section_heading: Text?
  column_heading: Text?
  tree: Text?
  icon: Text
  icon_hl: Text
  label_segments: List<StyledSpan>
  gap: Text?
  tail_segments: List<StyledSpan>
}

model PickerListModel {
  id: Id
  empty: Bool
  items: List<PickerListItem>
}

port PickerListPort {
  in model: PickerListModel
  out select(row_index: Number)
}

export view PickerList(list_port: PickerListPort) {
  <buffer mode="generated" key={list_port.model.id}>
    <g direction="column" gap={0}>
      when list_port.model.empty {
        <g direction="row" gap={0}>
          <text>{"  "}</text>
          <text fill="UiMuted">{"no matches"}</text>
        </g>
      } else {
        for item in list_port.model.items key item.id {
          when let heading = item.section_heading {
            <g direction="row" gap={0}>
              <text>{" "}</text>
              <text fill="UiMuted">{heading}</text>
            </g>
          }
          when let columns = item.column_heading {
            <g direction="row" gap={0}>
              <text>{" "}</text>
              <text fill="UiMuted">{columns}</text>
            </g>
          }
          <g direction="row" gap={0} on:select={list_port.select(item.row_index)}>
            <text>{" "}</text>
            when let tree = item.tree {
              <text fill="UiMuted">{tree}</text>
            }
            <text fill={item.icon_hl}>{item.icon}</text>
            <text>{" "}</text>
            <StyledSpans spans={item.label_segments} />
            when let gap = item.gap {
              <text>{gap}</text>
            }
            <StyledSpans spans={item.tail_segments} />
          </g>
        }
      }
    </g>
  </buffer>
}
