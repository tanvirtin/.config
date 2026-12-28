use { KeyHint, StyledSpan } from "./primitives.pact"

model StatusLineModel {
  id: Id
  kind: "held" | "loading" | "subagents" | "waiting" | "working"
  icon: Text
  icon_hl: Text
  lead_spans: List<StyledSpan>
  has_mid_space: Bool
  mid_spans: List<StyledSpan>
  prompt_text: Text
  has_elapsed: Bool
  elapsed_text: Text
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
          for span in status.model.lead_spans key span.id {
            when span.has_hl {
              <text fill={span.hl}>{span.text}</text>
            } else {
              <text>{span.text}</text>
            }
          }
          <text fill="UiMuted">{status.model.tail_text}</text>
        } else {
          when status.model.kind == "subagents" {
            for span in status.model.lead_spans key span.id {
              when span.has_hl {
                <text fill={span.hl}>{span.text}</text>
              } else {
                <text>{span.text}</text>
              }
            }
            <text fill="UiMuted">{status.model.tail_text}</text>
          } else {
            when status.model.kind == "waiting" {
              <text>{" "}</text>
              for span in status.model.lead_spans key span.id {
                when span.has_hl {
                  <text fill={span.hl}>{span.text}</text>
                } else {
                  <text>{span.text}</text>
                }
              }
              <text>{" "}</text>
              for span in status.model.mid_spans key span.id {
                when span.has_hl {
                  <text fill={span.hl}>{span.text}</text>
                } else {
                  <text>{span.text}</text>
                }
              }
              <text fill="UiPromptBar">{status.model.prompt_text}</text>
              <text fill="UiMuted">{" · answer the prompt, or "}</text>
              <KeyHint shortcut={status.model.interrupt_key} label=" to interrupt" />
            } else {
              <text>{" "}</text>
              for span in status.model.lead_spans key span.id {
                when span.has_hl {
                  <text fill={span.hl}>{span.text}</text>
                } else {
                  <text>{span.text}</text>
                }
              }
              when status.model.has_mid_space {
                <text>{" "}</text>
              }
              for span in status.model.mid_spans key span.id {
                when span.has_hl {
                  <text fill={span.hl}>{span.text}</text>
                } else {
                  <text>{span.text}</text>
                }
              }
              when status.model.has_elapsed {
                <text fill="UiMuted">{status.model.elapsed_text}</text>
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
