model Diff {
  path: Text
}

model ToolCall {
  id: Id
  title: Text
  status: "pending" | "running" | "completed" | "failed"
  diffs: List<Diff>
}

model Thread {
  id: Id
  tools: List<ToolCall>
}

port AgentSession {
  in thread: Thread
  out inspect_diff(call_id: Id, path: Text)
}

<defs>
  <rect id="card" stroke="#3b4261" rx={4} padding={1} />
  <circle id="dot" cx={8} cy={8} r={5} />
</defs>

export component StatusBadge(status: Text) {
  derive color = if status == "failed" then theme.error else theme.success
  derive glyph = if status == "failed" then "x" else "*"

  <g direction="row" gap={1}>
    <svg width={2} height={1} viewBox="0 0 16 16" fallback={glyph}>
      <use href="#dot" fill={color} opacity={0.9} />
    </svg>
    <text fill={color} font-weight="bold">{status}</text>
  </g>
}

export view LiveTranscript(session: AgentSession) {
  state expanded: Id? = none

  <buffer mode="generated" key={session.thread.id}>
    <g direction="column" gap={0} fill={theme.normal}>
      for call in session.thread.tools key call.id {
        <rect style="#card" on:activate={expanded = if expanded == call.id then none else call.id}>
          <g direction="row" gap={1}>
            <StatusBadge status={call.status} />
            <text font-weight="bold">{call.title}</text>
          </g>
          when expanded == call.id {
            for diff in call.diffs key diff.path {
              <text fill={theme.added} on:inspect={session.inspect_diff(call.id, diff.path)}>{diff.path}</text>
            }
          }
        </rect>
      }
    </g>
  </buffer>
}
