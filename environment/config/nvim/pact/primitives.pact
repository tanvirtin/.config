<defs>
  <rect id="panel-card" stroke="UiBorder" rx={4} />
  <circle id="status-dot" cx={8} cy={8} r={5} />
</defs>

model LineRow {
  id: Id
  line: Text
}

model TonedRow {
  id: Id
  line: Text
  hl: Text
}

model StyledSpan {
  id: Id
  text: Text
  hl: Text?
}

export component StyledSpans(spans: List<StyledSpan>) {
  <g direction="row" gap={0}>
    for span in spans key span.id {
      when let hl = span.hl {
        <text fill={hl}>{span.text}</text>
      } else {
        <text>{span.text}</text>
      }
    }
  </g>
}

export component SectionHeader(title: Text) {
  <text fill="UiTitle" stroke="UiSurfaceRaised">{title}</text>
}

export component KeyHint(shortcut: Text, label: Text) {
  <g direction="row" gap={0}>
    <text fill="UiAccent">{shortcut}</text>
    <text fill="UiMuted">{label}</text>
  </g>
}

export component IndentedRow(content: Text, tone: Text) {
  <g direction="row" gap={0}>
    <text>{"   "}</text>
    <text fill={tone}>{content}</text>
  </g>
}

export component KeyValueRow(label: Text, value: Text, tone: Text?) {
  <g direction="row" gap={0}>
    <text>{" "}</text>
    <text fill="UiMuted">{label}</text>
    <text>{"  "}</text>
    when let fill_tone = tone {
      <text fill={fill_tone}>{value}</text>
    } else {
      <text>{value}</text>
    }
  </g>
}
