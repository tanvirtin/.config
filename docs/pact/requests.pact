model AskOption {
  id: Id
  label: Text
}

model PendingAsk {
  id: Id
  origin: Text
  summary: Text
  scope: Text
  open: Bool
  accepts_text: Bool
  failed: Bool
  error: Text
  options: List<AskOption>
}

model PolicyRule {
  id: Id
  description: Text
  removable: Bool
}

model PolicyView {
  id: Id
  scope: Text
  rules: List<PolicyRule>
}

port AskPort {
  in request: PendingAsk
  out answer_permission(request_id: Id, option_id: Id)
  out submit_answer(request_id: Id, text: Text)
  out dismiss_request(request_id: Id)
}

port PermissionsPort {
  in policy: PolicyView
  out remove_rule(policy_id: Id, rule_id: Id)
  out reload_rules(policy_id: Id)
  out close_permissions(policy_id: Id)
}

<defs>
  <rect id="ask-card" stroke="#e0af68" rx={4} padding={1} />
</defs>

export component Ask(ask: AskPort) {
  state draft: Text = ""

  <rect style="#ask-card">
    <g direction="column" gap={0} on:dismiss={ask.dismiss_request(ask.request.id)}>
      <text fill={theme.muted}>{ask.request.origin}</text>
      <text fill={theme.normal} font-weight="bold">{ask.request.summary}</text>
      <text fill={theme.warn}>{ask.request.scope}</text>

      for option in ask.request.options key option.id {
        <text
          fill={if ask.request.open then theme.accent else theme.muted}
          on:activate={ask.answer_permission(ask.request.id, option.id)}
        >
          {option.label}
        </text>
      }

      when ask.request.accepts_text {
        <input
          value={draft}
          placeholder="Answer…"
          on:change={draft = value}
          on:submit={ask.submit_answer(ask.request.id, draft)}
        />
      }

      when ask.request.failed {
        <text fill={theme.error}>{ask.request.error}</text>
      }
    </g>
  </rect>
}

export view Permissions(perms: PermissionsPort) {
  <buffer mode="generated" key={perms.policy.id}>
    <g
      direction="column"
      gap={0}
      on:refresh={perms.reload_rules(perms.policy.id)}
      on:dismiss={perms.close_permissions(perms.policy.id)}
    >
      <text fill={theme.accent} font-weight="bold">{perms.policy.scope}</text>
      for rule in perms.policy.rules key rule.id {
        <g direction="row" gap={1}>
          <text fill={theme.normal}>{rule.description}</text>
          when rule.removable {
            <text fill={theme.error} on:activate={perms.remove_rule(perms.policy.id, rule.id)}>Remove</text>
          }
        </g>
      }
    </g>
  </buffer>
}
