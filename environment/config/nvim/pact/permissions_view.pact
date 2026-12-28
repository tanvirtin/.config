model WaitingRow {
  id: Id
  line: Text
  hl: Text
}

model GrantRow {
  id: Id
  tool: Text
  line: Text
}

model RuleRow {
  id: Id
  line: Text
  hl: Text
}

model ProblemRow {
  id: Id
  line: Text
}

model DecisionRow {
  id: Id
  line: Text
  hl: Text
}

model PermissionsProjection {
  id: Id
  mode_line: Text
  has_policy: Bool
  policy_line: Text
  waiting_heading: Text
  waiting: List<WaitingRow>
  grants_heading: Text
  grants: List<GrantRow>
  no_grants: Bool
  rules_heading: Text
  rules: List<RuleRow>
  supported: Bool
  problems: List<ProblemRow>
  decisions_heading: Text
  decisions: List<DecisionRow>
  footer: Text
}

port PermissionsPort {
  in model: PermissionsProjection
  out act_grant(tool: Text)
  out act_rule(rule_id: Id)
}

export view PermissionsView(perms: PermissionsPort) {
  <buffer mode="generated" key={perms.model.id}>
    <g direction="column" gap={0}>
      <text fill="UiAccent">{perms.model.mode_line}</text>
      when perms.model.has_policy {
        <text fill="UiMuted">{perms.model.policy_line}</text>
      }

      <text />
      <text fill="UiTitle" stroke="UiSurfaceRaised">{perms.model.waiting_heading}</text>
      for item in perms.model.waiting key item.id {
        <text fill={item.hl}>{item.line}</text>
      }

      <text />
      <text fill="UiTitle" stroke="UiSurfaceRaised">{perms.model.grants_heading}</text>
      for grant in perms.model.grants key grant.id {
        <text on:act={perms.act_grant(grant.tool)}>{grant.line}</text>
      }
      when perms.model.no_grants {
        <text fill="UiMuted">{"  none: \"always\" answers the agent keeps are saved below"}</text>
      }

      <text />
      <text fill="UiTitle" stroke="UiSurfaceRaised">{perms.model.rules_heading}</text>
      for rule in perms.model.rules key rule.id {
        <text fill={rule.hl} on:act={perms.act_rule(rule.id)}>{rule.line}</text>
      }
      when !perms.model.supported {
        <text fill="UiMuted">{"  this agent does not say where it saves its rules"}</text>
      }
      for problem in perms.model.problems key problem.id {
        <text fill="UiWarn">{problem.line}</text>
      }

      <text />
      <text fill="UiTitle" stroke="UiSurfaceRaised">{perms.model.decisions_heading}</text>
      for decision in perms.model.decisions key decision.id {
        <text fill={decision.hl}>{decision.line}</text>
      }

      <text />
      <text fill="UiMuted">{perms.model.footer}</text>
    </g>
  </buffer>
}
