model Diff {
  path: Text
}

model Call {
  id: Id
  title: Text
  status: "pending" | "running" | "completed" | "failed"
  diffs: List<Diff>
}

model Turn {
  id: Id
  tools: List<Call>
}

model Thread {
  id: Id
  turns: List<Turn>
}

export view Tools(thread: Thread) {
  <buffer mode="generated" key={thread.id}>
    <g direction="column" gap={0}>
      for turn in thread.turns key turn.id {
        for call in turn.tools key call.id {
          <g direction="column" gap={0}>
            <g direction="row" gap={1}>
              <text fill={if call.status == "failed" then theme.error else theme.accent} font-weight="bold">{call.status}</text>
              <text>{call.title}</text>
            </g>
            for diff in call.diffs key diff.path {
              <text fill={theme.added}>{diff.path}</text>
            }
          </g>
        }
      }
    </g>
  </buffer>
}
