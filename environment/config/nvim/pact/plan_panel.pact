model PlanStep {
  id: Id
  prefix: Text
  prefix_hl: Text
  content: Text
  completed: Bool
}

model PlanPanelModel {
  id: Id
  title: Text
  steps: List<PlanStep>
}

port PlanPanelPort {
  in model: PlanPanelModel
}

export view PlanPanel(panel: PlanPanelPort) {
  <window mode="popup" relative="win" anchor="NE" style="minimal" border="rounded" focusable={false} enter={false} zindex={40} wrap={false} winhl="Normal:UiNormal,FloatBorder:UiMuted">
    <buffer mode="generated" key={panel.model.id}>
      <g direction="column" gap={0}>
        <text fill="UiTitle">{panel.model.title}</text>
        for step in panel.model.steps key step.id {
          <g direction="row" gap={0}>
            <text fill={step.prefix_hl}>{step.prefix}</text>
            when step.completed {
              <text fill="UiMuted">{step.content}</text>
            } else {
              <text>{step.content}</text>
            }
          </g>
        }
      </g>
    </buffer>
  </window>
}
