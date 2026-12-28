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
  more_refs_text: Text?
}

port InfoLensPort {
  in model: InfoLensModel
  out open_ref(ref_index: Number)
  out close()
}

export view InfoLens(info: InfoLensPort) {
  <window
    mode="popup"
    wrap={true}
    linebreak={true}
    conceallevel={2}
    concealcursor="nc"
    number={false}
    relativenumber={false}
    signcolumn="no"
    cursorline={false}
    winhl="Normal:UiComposer,EndOfBuffer:UiComposer"
  >
    <buffer mode="generated" key={info.model.id}>
      <key lhs="q" desc="Close" on:press={info.close()} />
      <key lhs="<Esc>" desc="Close" on:press={info.close()} />
      <key lhs="<CR>" event="open" desc="Open the reference under the cursor" />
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
          when let more_refs = info.model.more_refs_text {
            <text>{more_refs}</text>
          }
        } else {
          <text>{"*Not used anywhere else*"}</text>
        }
      </g>
    </buffer>
  </window>
}
