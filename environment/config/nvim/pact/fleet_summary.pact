use { IndentedRow } from "./primitives.pact"

model FleetSummaryMember {
  id: Id
  key: Text
  tone: Text
}

model FleetSummaryModel {
  id: Id
  title: Text
  members: List<FleetSummaryMember>
}

port FleetSummaryPort {
  in model: FleetSummaryModel
}

export view FleetSummary(summary: FleetSummaryPort) {
  <buffer mode="generated" key={summary.model.id}>
    <g direction="column" gap={0}>
      <text fill="UiToolName">{format("-> %s", summary.model.title)}</text>
      for member in summary.model.members key member.id {
        <IndentedRow content={member.key} tone={member.tone} />
      }
    </g>
  </buffer>
}
