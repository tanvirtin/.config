model AskChoice {
  id: Id
  key_label: Text
  has_check: Bool
  check_text: Text
  label_text: Text
  has_description: Bool
  description_text: Text
}

model AskCardModel {
  id: Id
  kind: "permission" | "elicitation"
  icon: Text
  icon_hl: Text
  has_asker: Bool
  asker: Text
  prompt_text: Text
  has_step: Bool
  step_text: Text
  step_bar: Text
  has_more: Bool
  more_text: Text
  has_label: Bool
  label_text: Text
  has_url: Bool
  url_text: Text
  has_writing: Bool
  writing_text: Text
  has_error: Bool
  error_text: Text
  decline_key: Text
  interrupt_key: Text
  choices: List<AskChoice>
}

port AskCardPort {
  in card: AskCardModel
  out choose(key_label: Text)
  out decline()
  out interrupt()
}

export view AskCard(ask: AskCardPort) {
  <buffer mode="generated" key={ask.card.id}>
    <g direction="column" gap={0}>
      when ask.card.kind == "permission" {
        <g direction="row" gap={0}>
          <text fill={ask.card.icon_hl}>{ask.card.icon}</text>
          when ask.card.has_asker {
            <text fill="UiAccent">{ask.card.asker}</text>
          }
          <text fill="UiWarn">{"Allow "}</text>
          <text fill="UiPromptBar">{ask.card.prompt_text}</text>
          <text fill="UiWarn">{"?"}</text>
          when ask.card.has_more {
            <text fill="UiMuted">{ask.card.more_text}</text>
          }
        </g>

        for choice in ask.card.choices key choice.id {
          <g direction="row" gap={0} on:activate={ask.choose(choice.key_label)}>
            <text>{"   "}</text>
            <text fill="UiAccent">{choice.key_label}</text>
            <text>{choice.label_text}</text>
          </g>
        }

        <g direction="row" gap={0} on:interrupt={ask.interrupt()}>
          <text>{"   "}</text>
          <text fill="UiAccent">{ask.card.interrupt_key}</text>
          <text fill="UiMuted">{" interrupt"}</text>
        </g>
      } else {
        <g direction="row" gap={0}>
          <text fill={ask.card.icon_hl}>{ask.card.icon}</text>
          when ask.card.has_asker {
            <text fill="UiAccent">{ask.card.asker}</text>
          }
          <text fill="UiPromptBar">{ask.card.prompt_text}</text>
          when ask.card.has_step {
            <text fill="UiMuted">{ask.card.step_text}</text>
            <text fill="UiAccent">{ask.card.step_bar}</text>
          }
          when ask.card.has_more {
            <text fill="UiMuted">{ask.card.more_text}</text>
          }
        </g>

        when ask.card.has_label {
          <g direction="row" gap={0}>
            <text>{"   "}</text>
            <text fill="UiWarn">{ask.card.label_text}</text>
          </g>
        }

        when ask.card.has_url {
          <g direction="row" gap={0}>
            <text>{"   "}</text>
            <text fill="UiPath">{ask.card.url_text}</text>
          </g>
        }

        when ask.card.has_writing {
          <g direction="row" gap={0}>
            <text>{"   "}</text>
            <text fill="UiMuted">{"write "}</text>
            <text fill="UiPromptBar">{ask.card.writing_text}</text>
            <text fill="UiMuted">{" in the composer, or close it to go back"}</text>
          </g>
        }

        for choice in ask.card.choices key choice.id {
          <g direction="row" gap={0} on:activate={ask.choose(choice.key_label)}>
            <text>{"   "}</text>
            <text fill="UiAccent">{choice.key_label}</text>
            <text>{" "}</text>
            when choice.has_check {
              <text fill="UiAccent">{choice.check_text}</text>
            }
            <text>{choice.label_text}</text>
            when choice.has_description {
              <text fill="UiMuted">{choice.description_text}</text>
            }
          </g>
        }

        when ask.card.has_error {
          <g direction="row" gap={0}>
            <text>{"   "}</text>
            <text fill="UiWarn">{ask.card.error_text}</text>
          </g>
        }

        <g direction="row" gap={0}>
          <text>{"   "}</text>
          <text fill="UiAccent" on:decline={ask.decline()}>{ask.card.decline_key}</text>
          <text fill="UiMuted">{" decline   "}</text>
          <text fill="UiAccent" on:interrupt={ask.interrupt()}>{ask.card.interrupt_key}</text>
          <text fill="UiMuted">{" interrupt"}</text>
        </g>
      }
    </g>
  </buffer>
}
