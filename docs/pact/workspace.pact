model PaneSummary {
  id: Id
  kind: "source" | "thread" | "results" | "tree" | "diff" | "review" | "mail" | "rules" | "operations" | "terminal" | "foreign"
  title: Text
  focused: Bool
}

model OverlaySummary {
  id: Id
  kind: "find" | "sessions" | "lens" | "complete" | "pinned"
  title: Text
}

model ShellModel {
  id: Id
  cwd: Text
  can_compose: Bool
  panes: List<PaneSummary>
  overlays: List<OverlaySummary>
}

port WorkspacePort {
  in shell: ShellModel
  out focus_pane(pane_id: Id)
  out focus_overlay(overlay_id: Id)
  out find_files(cwd: Text)
  out grep_project(cwd: Text)
  out switch_sessions()
  out toggle_explorer()
  out open_composer(workspace_id: Id)
}

<defs>
  <rect id="pane-frame" stroke="#3b4261" rx={4} padding={1} />
  <rect id="overlay-frame" stroke="#7aa2f7" rx={4} padding={1} />
</defs>

export view Workspace(ws: WorkspacePort) {
  <buffer mode="generated" key={ws.shell.id}>
    <g
      direction="column"
      gap={1}
      on:files={ws.find_files(ws.shell.cwd)}
      on:grep={ws.grep_project(ws.shell.cwd)}
      on:sessions={ws.switch_sessions()}
      on:explorer={ws.toggle_explorer()}
      on:compose_here={ws.open_composer(ws.shell.id)}
    >
      <text fill={theme.accent} font-weight="bold">{ws.shell.cwd}</text>

      for pane in ws.shell.panes key pane.id {
        <rect style="#pane-frame" on:activate={ws.focus_pane(pane.id)}>
          <g direction="row" gap={1}>
            <text fill={theme.muted}>{pane.kind}</text>
            <text fill={if pane.focused then theme.accent else theme.normal} font-weight={if pane.focused then "bold" else "normal"}>{pane.title}</text>
          </g>
        </rect>
      }

      for popup in ws.shell.overlays key popup.id {
        <rect style="#overlay-frame" on:activate={ws.focus_overlay(popup.id)}>
          <g direction="row" gap={1}>
            <text fill={theme.warn}>{popup.kind}</text>
            <text fill={theme.normal}>{popup.title}</text>
          </g>
        </rect>
      }
    </g>
  </buffer>
}
