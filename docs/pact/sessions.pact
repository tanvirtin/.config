model SessionRow {
  id: Id
  title: Text
  state: "idle" | "running" | "waiting" | "failed"
  model: Text
  cost: Text
  elapsed: Text
  unread: Text
  has_mail: Bool
  selected: Bool
}

model SessionGroup {
  id: Id
  title: Text
  show_title: Bool
  rows: List<SessionRow>
}

model SessionPicker {
  workspace: Id
  summary: Text
  query: Text
  loading: Bool
  empty: Bool
  failed: Bool
  error: Text
  groups: List<SessionGroup>
}

model MailMessage {
  id: Id
  author: Text
  time: Text
  body: Text
}

model Mailbox {
  id: Id
  title: Text
  draft: Text
  draft_revision: Number
  messages: List<MailMessage>
}

port SessionsPort {
  in picker: SessionPicker
  out filter_sessions(query: Text)
  out select_session(session_id: Id)
  out toggle_branch(session_id: Id)
  out fork_session(session_id: Id)
  out delete_session(session_id: Id)
  out open_mail(session_id: Id)
  out close_picker()
}

port MailboxPort {
  in thread: Mailbox
  out send_mail(thread_id: Id, revision: Number)
  out reply_to(thread_id: Id, message_id: Id)
  out close_mail(thread_id: Id)
}

<defs>
  <circle id="state-dot" cx={8} cy={8} r={4} />
</defs>

export view Sessions(sessions: SessionsPort) {
  <buffer mode="generated" key={sessions.picker.workspace}>
    <g direction="column" gap={0} on:dismiss={sessions.close_picker()}>
      <text fill={theme.accent} font-weight="bold">{sessions.picker.summary}</text>
      <input
        value={sessions.picker.query}
        placeholder="Filter sessions"
        on:change={sessions.filter_sessions(value)}
      />

      when sessions.picker.loading {
        <text fill={theme.muted}>Loading sessions…</text>
      }
      when sessions.picker.empty {
        <text fill={theme.muted}>No matching sessions</text>
      }

      for group in sessions.picker.groups key group.id {
        <g direction="column" gap={0}>
          when group.show_title {
            <text fill={theme.muted}>{group.title}</text>
          }
          for item in group.rows key item.id {
            <g
              direction="row"
              gap={1}
              on:activate={sessions.select_session(item.id)}
              on:fold={sessions.toggle_branch(item.id)}
              on:fork={sessions.fork_session(item.id)}
              on:delete={sessions.delete_session(item.id)}
              on:mail={sessions.open_mail(item.id)}
            >
              <svg width={2} height={1} viewBox="0 0 16 16" fallback={if item.state == "failed" then "x" else "*"}>
                <use href="#state-dot" fill={if item.state == "failed" then theme.error else theme.accent} />
              </svg>
              <text fill={if item.selected then theme.accent else theme.normal} font-weight={if item.selected then "bold" else "normal"}>{item.title}</text>
              <text fill={theme.muted}>{item.state}</text>
              when item.has_mail {
                <text fill={theme.warn}>{item.unread}</text>
              }
              <text fill={theme.muted}>{item.model}</text>
            </g>
          }
        </g>
      }

      when sessions.picker.failed {
        <text fill={theme.error}>{sessions.picker.error}</text>
      }
    </g>
  </buffer>
}

export view Mail(mailbox: MailboxPort) {
  <buffer mode="generated" key={mailbox.thread.id}>
    <g direction="column" gap={1} on:dismiss={mailbox.close_mail(mailbox.thread.id)}>
      <text fill={theme.accent} font-weight="bold">{mailbox.thread.title}</text>
      for message in mailbox.thread.messages key message.id {
        <g direction="column" gap={0}>
          <g direction="row" gap={1}>
            <text fill={theme.accent} font-weight="bold">{message.author}</text>
            <text fill={theme.muted}>{message.time}</text>
            <text fill={theme.warn} on:activate={mailbox.reply_to(mailbox.thread.id, message.id)}>Reply</text>
          </g>
          <text fill={theme.normal}>{message.body}</text>
        </g>
      }
      <input
        value={mailbox.thread.draft}
        placeholder="Reply…"
        on:submit={mailbox.send_mail(mailbox.thread.id, mailbox.thread.draft_revision)}
      />
    </g>
  </buffer>
}
