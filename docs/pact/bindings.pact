model KeyBinding {
  id: Id
  scope: Text
  mode: Text
  chord: Text
  action: Text
}

model KeymapCatalog {
  id: Id
  title: Text
  bindings: List<KeyBinding>
}

port KeymapPort {
  in catalog: KeymapCatalog
  out invoke(scope: Text, action: Text)
  out dismiss()
}

<defs>
  <rect id="chord" stroke="#3b4261" rx={3} padding={1} />
</defs>

export view Bindings(keymap: KeymapPort) {
  state query: Text = ""

  <buffer mode="generated" key={keymap.catalog.id}>
    <g direction="column" gap={0} on:dismiss={keymap.dismiss()}>
      <text fill={theme.accent} font-weight="bold">{keymap.catalog.title}</text>
      <input value={query} placeholder="Filter bindings" on:change={query = value} />
      for item in keymap.catalog.bindings key item.id {
        when query == "" || contains(item.action, query) || contains(item.scope, query) {
          <g direction="row" gap={1} on:activate={keymap.invoke(item.scope, item.action)}>
            <text fill={theme.muted}>{item.scope}</text>
            <text fill={theme.warn}>{item.mode}</text>
            <text fill={theme.accent} font-weight="bold">{item.chord}</text>
            <text fill={theme.normal}>{item.action}</text>
          </g>
        }
      }
    </g>
  </buffer>
}
