use { StyledSpan } from "./primitives.pact"

model SearchResultRow {
  id: Id
  has_icon: Bool
  icon: Text
  icon_hl: Text
  label_segments: List<StyledSpan>
  has_description: Bool
  description: Text
}

model SearchResultsModel {
  id: Id
  rows: List<SearchResultRow>
  has_more: Bool
  more_text: Text
}

port SearchResultsPort {
  in model: SearchResultsModel
}

export view SearchResults(results: SearchResultsPort) {
  <buffer mode="generated" key={results.model.id}>
    <g direction="column" gap={0}>
      for row in results.model.rows key row.id {
        <g direction="row" gap={0}>
          <text>{" "}</text>
          when row.has_icon {
            <text fill={row.icon_hl}>{row.icon}</text>
            <text>{" "}</text>
          }
          for seg in row.label_segments key seg.id {
            when seg.has_hl {
              <text fill={seg.hl}>{seg.text}</text>
            } else {
              <text>{seg.text}</text>
            }
          }
          when row.has_description {
            <text>{"  "}</text>
            <text fill="UiMuted">{row.description}</text>
          }
        </g>
      }
      when results.model.has_more {
        <g direction="row" gap={0}>
          <text>{" "}</text>
          <text fill="UiMuted">{results.model.more_text}</text>
        </g>
      }
    </g>
  </buffer>
}
