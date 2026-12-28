use { LineRow } from "./primitives.pact"

model PanelModel {
  id: Id
  title: Text
  lines: List<LineRow>
}

port PanelPort {
  in model: PanelModel
}

export view PanelView(panel: PanelPort) {
  <buffer mode="generated" key={panel.model.id}>
    <g direction="column" gap={0}>
      <text>{format("# %s", panel.model.title)}</text>
      <text />
      for row in panel.model.lines key row.id {
        <text>{row.line}</text>
      }
    </g>
  </buffer>
}
