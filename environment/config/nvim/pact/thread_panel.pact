use { LineRow } from "./primitives.pact"

model MailMessage {
  id: Id
  heading: Text
  target: Text
  body_lines: List<LineRow>
}

model MailThread {
  id: Id
  has_leading_gap: Bool
  heading: Text
  messages: List<MailMessage>
}

model ThreadPanelModel {
  id: Id
  empty: Bool
  empty_text: Text
  threads: List<MailThread>
}

port ThreadPanelPort {
  in model: ThreadPanelModel
  out jump(target: Text)
}

export view ThreadPanel(panel: ThreadPanelPort) {
  <buffer mode="generated" key={panel.model.id}>
    <g direction="column" gap={0}>
      when panel.model.empty {
        <text>{panel.model.empty_text}</text>
      } else {
        for thread in panel.model.threads key thread.id {
          when thread.has_leading_gap {
            <text />
          }
          <text>{thread.heading}</text>
          for message in thread.messages key message.id {
            <text />
            <g direction="column" gap={0} on:jump={panel.jump(message.target)}>
              <text>{message.heading}</text>
              <text />
              for body in message.body_lines key body.id {
                <text>{body.line}</text>
              }
            </g>
          }
        }
      }
    </g>
  </buffer>
}
