popup DiagnosticsPopup(
  title = "Diagnostics",
  border = "rounded",
  width = 64,
  key = "<leader>xd",
  command = "PactDiagnostics"
) {
  <svg>
    when len(editor.diagnostics) == 0 {
      <text fill="UiMuted">No diagnostics in current buffer</text>
    } else {
      for diag in editor.diagnostics key diag.id {
        <text on:activate={editor.jump(diag.bufnr, diag.line, diag.col)}>
          <tspan fill="UiMuted">{diag.line}:{diag.col} </tspan>
          <tspan fill={diag.severity == "error" ? "UiError" : "UiWarn"} font-weight="bold">{diag.severity} </tspan>
          <tspan fill="UiNormal">{diag.message}</tspan>
        </text>
      }
    }
  </svg>
}
