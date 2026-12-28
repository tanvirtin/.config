model OperationAction {
  id: Id
  name: Text
  available: Bool
}

model OperationGroup {
  id: Id
  label: Text
  actions: List<OperationAction>
}

model PlanChange {
  id: Id
  effect: Text
  target: Text
  reason: Text
}

model OperationState {
  id: Id
  root: Text
  plan_id: Id
  revision: Number
  ready: Bool
  writable: Bool
  current: Bool
  failed: Bool
  summary: Text
  problem: Text
  output: Text
  groups: List<OperationGroup>
  changes: List<PlanChange>
}

port OperationsPort {
  in ops: OperationState
  out preview_operation(workspace_id: Id, action_id: Id)
  out request_apply(plan_id: Id, revision: Number)
}

<defs>
  <rect id="op-card" stroke="#3b4261" rx={4} padding={1} />
</defs>

export view Operations(ops_port: OperationsPort) {
  <buffer mode="generated" key={ops_port.ops.id}>
    <g direction="column" gap={1}>
      <text fill={theme.accent} font-weight="bold">{ops_port.ops.root}</text>

      for group in ops_port.ops.groups key group.id {
        <rect style="#op-card">
          <g direction="column" gap={0}>
            <text fill={theme.accent} font-weight="bold">{group.label}</text>
            for action in group.actions key action.id {
              <text
                fill={if action.available then theme.normal else theme.muted}
                on:activate={ops_port.preview_operation(ops_port.ops.id, action.id)}
              >
                {action.name}
              </text>
            }
          </g>
        </rect>
      }

      when ops_port.ops.ready {
        <g direction="column" gap={0}>
          <text fill={theme.normal}>{ops_port.ops.summary}</text>
          for change in ops_port.ops.changes key change.id {
            <g direction="row" gap={1}>
              <text fill={theme.warn}>{change.effect}</text>
              <text fill={theme.normal}>{change.target}</text>
              <text fill={theme.muted}>{change.reason}</text>
            </g>
          }
          when ops_port.ops.writable && ops_port.ops.current {
            <text
              fill={theme.success}
              font-weight="bold"
              on:activate={ops_port.request_apply(ops_port.ops.plan_id, ops_port.ops.revision)}
            >
              Review and apply
            </text>
          }
        </g>
      }

      when ops_port.ops.failed {
        <text fill={theme.error}>{ops_port.ops.problem}</text>
      }

      <text fill={theme.muted}>{ops_port.ops.output}</text>
    </g>
  </buffer>
}
