use { LineRow } from "./primitives.pact"

model ReferenceRow {
  id: Id
  ref_index: Number
  line: Text
}

model InfoLensModel {
  id: Id
  has_hover: Bool
  hover_lines: List<LineRow>
  hover_truncated: Bool
  has_refs: Bool
  refs_heading: Text
  refs: List<ReferenceRow>
  has_more_refs: Bool
  more_refs_text: Text
}

port InfoLensPort {
  in model: InfoLensModel
  out open_ref(ref_index: Number)
}

export view InfoLens(info: InfoLensPort) {
  <buffer mode="generated" key={info.model.id}>
    <g direction="column" gap={0}>
      when info.model.has_hover {
        for item in info.model.hover_lines key item.id {
          <text>{item.line}</text>
        }
        when info.model.hover_truncated {
          <text>{"…"}</text>
        }
      } else {
        <text>{"*No hover information*"}</text>
      }

      <text />

      when info.model.has_refs {
        <text>{info.model.refs_heading}</text>
        for ref in info.model.refs key ref.id {
          <text on:open={info.open_ref(ref.ref_index)}>{ref.line}</text>
        }
        when info.model.has_more_refs {
          <text>{info.model.more_refs_text}</text>
        }
      } else {
        <text>{"*Not used anywhere else*"}</text>
      }
    </g>
  </buffer>
}
