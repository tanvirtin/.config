use { StyledSpan, StyledSpans } from "./primitives.pact"

model CanvasLine {
  id: Id
  spans: List<StyledSpan>
}

model CanvasModel {
  id: Id
  rows: List<CanvasLine>
  ttl_ms: Number
}

port CanvasPort {
  in model: CanvasModel
  out close()
}

export view CanvasView(canvas: CanvasPort) {
  timer ttl after canvas.model.ttl_ms when canvas.model.ttl_ms > 0 { canvas.close() }

  <window mode="popup" border="rounded" focus={false} cursorline={false}>
    <buffer mode="generated" key={canvas.model.id}>
      <key lhs="q" desc="Close" on:press={canvas.close()} />
      <key lhs="<Esc>" desc="Close" on:press={canvas.close()} />
      <g direction="column" gap={0}>
        for row in canvas.model.rows key row.id {
          <g direction="row" gap={0}>
            <StyledSpans spans={row.spans} />
          </g>
        }
      </g>
    </buffer>
  </window>
}
