use { StyledSpan, StyledSpans } from "./primitives.pact"

model SearchIcon {
  glyph: Text
  hl: Text
}

model SearchResultRow {
  id: Id
  icon: SearchIcon?
  label_segments: List<StyledSpan>
  description: Text?
}

model SearchResultsModel {
  id: Id
  rows: List<SearchResultRow>
  empty_text: Text?
  more_text: Text?
}

port SearchResultsPort {
  in model: SearchResultsModel
}

export view SearchResults(results: SearchResultsPort) {
  <buffer mode="generated" key={results.model.id}>
    <g direction="column" gap={0}>
      when let placeholder = results.model.empty_text {
        <g direction="row" gap={0}>
          <text>{" "}</text>
          <text fill="UiMuted">{placeholder}</text>
        </g>
      } else {
        for row in results.model.rows key row.id {
          <g direction="row" gap={0}>
            <text>{" "}</text>
            when let icon = row.icon {
              <text fill={icon.hl}>{icon.glyph}</text>
              <text>{" "}</text>
            }
            <StyledSpans spans={row.label_segments} />
            when let desc = row.description {
              <text>{"  "}</text>
              <text fill="UiMuted">{desc}</text>
            }
          </g>
        }
        when let more = results.model.more_text {
          <g direction="row" gap={0}>
            <text>{" "}</text>
            <text fill="UiMuted">{more}</text>
          </g>
        }
      }
    </g>
  </buffer>
}
