use { StyledSpan } from "./primitives.pact"

model CanvasLine {
  id: Id
  spans: List<StyledSpan>
}

model CanvasModel {
  id: Id
  rows: List<CanvasLine>
}

port CanvasPort {
  in model: CanvasModel
  out close()
}

export view CanvasView(canvas: CanvasPort) {
  <window mode="popup" border="rounded" focus={false} cursorline={false}>
    <buffer mode="generated" key={canvas.model.id}>
      <key lhs="q" desc="Close" on:press={canvas.close()} />
      <key lhs="<Esc>" desc="Close" on:press={canvas.close()} />
      <g direction="column" gap={0}>
        for row in canvas.model.rows key row.id {
          <g direction="row" gap={0}>
            for span in row.spans key span.id {
              when span.has_hl {
                <text fill={span.hl}>{span.text}</text>
              } else {
                <text>{span.text}</text>
              }
            }
          </g>
        }
      </g>
    </buffer>
  </window>
}
