model TranscriptBlock {
  id: Id
  kind: "prompt" | "reply" | "thought" | "tool" | "plan" | "notice" | "terminal"
  title: Text
  body: Text
  status: Text
}

model ConversationModel {
  id: Id
  agent: Text
  status: Text
  running: Bool
  usage: Text
  cost: Text
  fleet_label: Text
  blocks: List<TranscriptBlock>
}

port ConversationPort {
  in thread: ConversationModel
  out open_composer(thread_id: Id)
  out cancel_turn(thread_id: Id)
  out activate_block(thread_id: Id, block_id: Id)
  out open_location(thread_id: Id, block_id: Id)
  out switch_sessions()
  out review_changes(thread_id: Id)
  out manage_permissions(thread_id: Id)
}

<defs>
  <rect id="tool-block" stroke="#3b4261" rx={4} padding={1} />
  <circle id="status-dot" cx={8} cy={8} r={4} />
</defs>

export component Entry(block: TranscriptBlock) {
  state folded: Bool = false
  derive tone = if block.kind == "prompt" then theme.accent else (if block.kind == "notice" then theme.warn else theme.normal)

  <g direction="column" gap={0} on:activate={folded = !folded}>
    when block.kind == "tool" {
      <rect style="#tool-block">
        <g direction="row" gap={1}>
          <svg width={2} height={1} viewBox="0 0 16 16" fallback={if block.status == "failed" then "x" else "*"}>
            <use href="#status-dot" fill={if block.status == "failed" then theme.error else theme.success} />
          </svg>
          <text fill={theme.normal} font-weight="bold">{block.title}</text>
          <text fill={theme.muted}>{block.status}</text>
        </g>
        when !folded {
          <text fill={theme.muted}>{block.body}</text>
        }
      </rect>
    } else {
      <text fill={tone}>{block.body}</text>
    }
  </g>
}

export view Conversation(convo: ConversationPort) {
  <buffer mode="generated" key={convo.thread.id}>
    <g
      direction="column"
      gap={1}
      on:write={convo.open_composer(convo.thread.id)}
      on:interrupt={convo.cancel_turn(convo.thread.id)}
      on:changes={convo.review_changes(convo.thread.id)}
      on:permissions={convo.manage_permissions(convo.thread.id)}
    >
      for block in convo.thread.blocks key block.id {
        <g direction="column" gap={0} on:open={convo.open_location(convo.thread.id, block.id)}>
          <Entry block={block} />
        </g>
      }

      <g direction="row" gap={1}>
        <text fill={theme.accent} font-weight="bold">{convo.thread.agent}</text>
        <text fill={theme.muted}>{convo.thread.status}</text>
        <text fill={theme.muted}>{convo.thread.usage}</text>
        <text fill={theme.muted}>{convo.thread.cost}</text>
        <text fill={theme.accent} on:activate={convo.switch_sessions()}>{convo.thread.fleet_label}</text>
      </g>
    </g>
  </buffer>
}
