use { LineRow } from "./primitives.pact"

model PanelModel {
  id: Id
  title: Text
  lines: List<LineRow>
}

port PanelPort {
  in model: PanelModel
  out close()
}

export view PanelView(panel: PanelPort) {
  <window mode="popup" border="rounded" wrap={true} cursorline={false} conceallevel={2} concealcursor="nc" linebreak={true}>
    <buffer mode="generated" key={panel.model.id}>
      <key lhs="q" desc="Close" on:press={panel.close()} />
      <key lhs="<Esc>" desc="Close" on:press={panel.close()} />
      <g direction="column" gap={0}>
        <text>{format("# %s", panel.model.title)}</text>
        <text />
        for row in panel.model.lines key row.id {
          <text>{row.line}</text>
        }
      </g>
    </buffer>
  </window>
}
