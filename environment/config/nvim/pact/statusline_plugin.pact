statusline Statusline {
  <svg>
    <text>
      <tspan fill="UiTitle" font-weight="bold">{editor.buffer.name}</tspan>
      when editor.buffer.modified {
        <tspan fill="UiWarn"> [+]</tspan>
      }
      <tspan fill="UiMuted"> {editor.cursor.line}:{editor.cursor.col}</tspan>
    </text>
  </svg>
}
