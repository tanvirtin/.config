model Change {
  id: Id
  summary: Text
  preview: Text
}

model ReviewModel {
  id: Id
  changes: List<Change>
}

port ReviewSession {
  in review: ReviewModel
  out open_diff(change_id: Id)
}

export view Review(session: ReviewSession) {
  <buffer mode="attached" key={session.review.id}>
    <g direction="column" gap={0}>
      for change in session.review.changes key change.id {
        <text fill={theme.added} on:inspect={session.open_diff(change.id)}>{change.summary}</text>
      }
    </g>
  </buffer>
}
