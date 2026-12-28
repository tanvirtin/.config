use { LineRow, TonedRow, SectionHeader } from "./primitives.pact"

model GrantRow {
  id: Id
  tool: Text
  line: Text
}

model PermissionsProjection {
  id: Id
  mode_line: Text
  has_policy: Bool
  policy_line: Text
  waiting_heading: Text
  waiting: List<TonedRow>
  grants_heading: Text
  grants: List<GrantRow>
  no_grants: Bool
  rules_heading: Text
  rules: List<TonedRow>
  supported: Bool
  problems: List<LineRow>
  decisions_heading: Text
  decisions: List<TonedRow>
  footer: Text
  key_act: Text
  key_refresh: Text
  key_mode: Text
  key_close: Text
}

port PermissionsPort {
  in model: PermissionsProjection
  out act_grant(tool: Text)
  out act_rule(rule_id: Id)
  out refresh()
  out cycle_mode()
  out close()
}

export view PermissionsView(perms: PermissionsPort) {
  <window mode="popup" border="rounded" width="70vw" max_height={30} wrap={false}>
    <buffer mode="generated" key={perms.model.id} filetype="agent_ui_permissions">
      <key lhs={perms.model.key_act} desc="Revoke the grant, or delete the saved rule, under the cursor" event="act" />
      <key lhs={perms.model.key_refresh} desc="Refresh" on:press={perms.refresh()} />
      <key lhs={perms.model.key_mode} desc="Next session mode" on:press={perms.cycle_mode()} />
      <key lhs={perms.model.key_close} desc="Close" on:press={perms.close()} />
      <key lhs="<Esc>" desc="Close" on:press={perms.close()} />
      <g direction="column" gap={0}>
        <text fill="UiAccent">{perms.model.mode_line}</text>
        when perms.model.has_policy {
          <text fill="UiMuted">{perms.model.policy_line}</text>
        }

        <text />
        <SectionHeader title={perms.model.waiting_heading} />
        for item in perms.model.waiting key item.id {
          <text fill={item.hl}>{item.line}</text>
        }

        <text />
        <SectionHeader title={perms.model.grants_heading} />
        for grant in perms.model.grants key grant.id {
          <text on:act={perms.act_grant(grant.tool)}>{grant.line}</text>
        }
        when perms.model.no_grants {
          <text fill="UiMuted">{"  none: \"always\" answers the agent keeps are saved below"}</text>
        }

        <text />
        <SectionHeader title={perms.model.rules_heading} />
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
        <SectionHeader title={perms.model.decisions_heading} />
        for decision in perms.model.decisions key decision.id {
          <text fill={decision.hl}>{decision.line}</text>
        }

        <text />
        <text fill="UiMuted">{perms.model.footer}</text>
      </g>
    </buffer>
  </window>
}
