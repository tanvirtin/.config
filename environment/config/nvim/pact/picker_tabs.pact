model PickerTabsModel {
  id: Id
  sessions_label: Text
  sessions_hl: Text
  agents_label: Text
  agents_hl: Text
}

port PickerTabsPort {
  in model: PickerTabsModel
}

export view PickerTabs(tabs: PickerTabsPort) {
  <buffer mode="generated" key={tabs.model.id}>
    <g direction="row" gap={0}>
      <text>{" "}</text>
      <text fill="UiTitle">{"Agent  "}</text>
      <text fill={tabs.model.sessions_hl}>{tabs.model.sessions_label}</text>
      <text>{"    "}</text>
      <text fill={tabs.model.agents_hl}>{tabs.model.agents_label}</text>
    </g>
  </buffer>
}
