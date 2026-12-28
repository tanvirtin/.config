model HelpRow {
  id: Id
  lhs: Text
  desc: Text
}

model HelpTableModel {
  id: Id
  rows: List<HelpRow>
}

port HelpTablePort {
  in model: HelpTableModel
}

export view HelpTable(help_port: HelpTablePort) {
  <buffer mode="generated" key={help_port.model.id}>
    <g direction="column" gap={0}>
      <text>{"| Key | Does |"}</text>
      <text>{"| --- | --- |"}</text>
      for row in help_port.model.rows key row.id {
        <g direction="row" gap={0}>
          <text>{"| `"}</text>
          <text>{row.lhs}</text>
          <text>{"` | "}</text>
          <text>{row.desc}</text>
          <text>{" |"}</text>
        </g>
      }
    </g>
  </buffer>
}
