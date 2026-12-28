model TestFailure {
  id: Id
  name: Text
  location: Text
  trace: Text
}

model TestRunModel {
  id: Id
  label: Text
  summary: Text
  completed: Number
  total: Number
  finished: Bool
  failures: List<TestFailure>
}

port TestRunPort {
  in run: TestRunModel
  out reveal(location: Text)
  out request_rerun(run_id: Id)
  out pin_surface(run_id: Id)
  out close_surface(run_id: Id)
}

<defs>
  <rect id="panel-card" stroke="#3b4261" rx={4} padding={1} />
  <rect id="trace-box" stroke="#f7768e" rx={2} padding={1} />
</defs>

export view TestRun(feed: TestRunPort) {
  state query: Text = ""
  state expanded: Id? = none

  <buffer mode="generated" key={feed.run.id}>
    <rect style="#panel-card">
      <g direction="column" gap={1}>
        <g direction="row" gap={1}>
          <text fill={theme.accent} font-weight="bold">{feed.run.label}</text>
          <svg width={8} height={1} viewBox="0 0 64 16" fallback={feed.run.summary}>
            <rect x={0} y={4} width={64} height={8} stroke={theme.border} rx={3} />
            <rect x={1} y={5} width={if feed.run.total > 0 then (feed.run.completed * 62) / feed.run.total else 0} height={6} fill={theme.success} rx={2} />
          </svg>
          <text fill={theme.muted}>{feed.run.summary}</text>
          <text fill={theme.accent} on:activate={feed.pin_surface(feed.run.id)}>Pin</text>
          <text fill={theme.muted} on:activate={feed.close_surface(feed.run.id)}>Close</text>
        </g>

        <input value={query} placeholder="Filter failures" on:change={query = value} />

        for failure in feed.run.failures key failure.id {
          when query == "" || contains(failure.name, query) {
            <g direction="column" gap={0}>
              <g direction="row" gap={1}>
                <text fill={theme.error} font-weight="bold">{failure.name}</text>
                <text fill={theme.accent} on:activate={feed.reveal(failure.location)}>Open</text>
                <text
                  fill={theme.warn}
                  on:activate={expanded = if expanded == failure.id then none else failure.id}
                >
                  Trace
                </text>
              </g>
              when expanded == failure.id {
                <rect style="#trace-box">
                  <text fill={theme.normal}>{failure.trace}</text>
                </rect>
              }
            </g>
          }
        }

        when feed.run.finished {
          <text fill={theme.success} font-weight="bold" on:activate={feed.request_rerun(feed.run.id)}>Rerun failed</text>
        }
      </g>
    </rect>
  </buffer>
}
