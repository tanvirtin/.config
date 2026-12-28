use { KeyHint, StyledSpan, StyledSpans } from "./primitives.pact"

model StatusLineModel {
  id: Id
  kind: "held" | "loading" | "subagents" | "waiting" | "working"
  icon: Text
  icon_hl: Text
  lead_spans: List<StyledSpan>
  has_mid_space: Bool
  mid_spans: List<StyledSpan>
  prompt_text: Text
  elapsed_text: Text?
  separator: Text
  interrupt_key: Text
  tail_text: Text
}

port StatusLinePort {
  in model: StatusLineModel
}

export view StatusLine(status: StatusLinePort) {
  <buffer mode="generated" key={status.model.id}>
    <g direction="row" gap={0}>
      when status.model.kind == "held" {
        <text fill={status.model.icon_hl}>{status.model.icon}</text>
        <text fill="UiWarn">{"waiting for a free turn: other sessions are running"}</text>
        <text fill="UiMuted">{" (max_running)"}</text>
      } else {
        when status.model.kind == "loading" {
          <StyledSpans spans={status.model.lead_spans} />
          <text fill="UiMuted">{status.model.tail_text}</text>
        } else {
          when status.model.kind == "subagents" {
            <StyledSpans spans={status.model.lead_spans} />
            <text fill="UiMuted">{status.model.tail_text}</text>
          } else {
            when status.model.kind == "waiting" {
              <text>{" "}</text>
              <StyledSpans spans={status.model.lead_spans} />
              <text>{" "}</text>
              <StyledSpans spans={status.model.mid_spans} />
              <text fill="UiPromptBar">{status.model.prompt_text}</text>
              <text fill="UiMuted">{" · answer the prompt, or "}</text>
              <KeyHint shortcut={status.model.interrupt_key} label=" to interrupt" />
            } else {
              <text>{" "}</text>
              <StyledSpans spans={status.model.lead_spans} />
              when status.model.has_mid_space {
                <text>{" "}</text>
              }
              <StyledSpans spans={status.model.mid_spans} />
              when let elapsed = status.model.elapsed_text {
                <text fill="UiMuted">{elapsed}</text>
              }
              <text fill="UiMuted">{status.model.separator}</text>
              <KeyHint shortcut={status.model.interrupt_key} label=" interrupt" />
            }
          }
        }
      }
    </g>
  </buffer>
}
