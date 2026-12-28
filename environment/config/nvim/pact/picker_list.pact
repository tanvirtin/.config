use { StyledSpan } from "./primitives.pact"

model PickerListItem {
  id: Id
  row_index: Number
  show_section: Bool
  section_heading: Text
  show_columns: Bool
  column_heading: Text
  has_tree: Bool
  tree: Text
  icon: Text
  icon_hl: Text
  label_segments: List<StyledSpan>
  has_gap: Bool
  gap: Text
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
          when item.show_section {
            <g direction="row" gap={0}>
              <text>{" "}</text>
              <text fill="UiMuted">{item.section_heading}</text>
            </g>
          }
          when item.show_columns {
            <g direction="row" gap={0}>
              <text>{" "}</text>
              <text fill="UiMuted">{item.column_heading}</text>
            </g>
          }
          <g direction="row" gap={0} on:select={list_port.select(item.row_index)}>
            <text>{" "}</text>
            when item.has_tree {
              <text fill="UiMuted">{item.tree}</text>
            }
            <text fill={item.icon_hl}>{item.icon}</text>
            <text>{" "}</text>
            for seg in item.label_segments key seg.id {
              when seg.has_hl {
                <text fill={seg.hl}>{seg.text}</text>
              } else {
                <text>{seg.text}</text>
              }
            }
            when item.has_gap {
              <text>{item.gap}</text>
            }
            for cell in item.tail_segments key cell.id {
              when cell.has_hl {
                <text fill={cell.hl}>{cell.text}</text>
              } else {
                <text>{cell.text}</text>
              }
            }
          </g>
        }
      }
    </g>
  </buffer>
}
