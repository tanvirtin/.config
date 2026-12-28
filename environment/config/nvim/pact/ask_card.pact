use { KeyHint, IndentedRow } from "./primitives.pact"

model AskChoice {
  id: Id
  key_label: Text
  check_text: Text?
  label_text: Text
  description_text: Text?
}

model AskStep {
  text: Text
  bar: Text
}

model AskCardModel {
  id: Id
  kind: "permission" | "elicitation"
  icon: Text
  icon_hl: Text
  asker: Text?
  prompt_text: Text
  step: AskStep?
  more_text: Text?
  label_text: Text?
  url_text: Text?
  writing_text: Text?
  error_text: Text?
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
          when let asker = ask.card.asker {
            <text fill="UiAccent">{asker}</text>
          }
          <text fill="UiWarn">{"Allow "}</text>
          <text fill="UiPromptBar">{ask.card.prompt_text}</text>
          <text fill="UiWarn">{"?"}</text>
          when let more = ask.card.more_text {
            <text fill="UiMuted">{more}</text>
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
          <KeyHint shortcut={ask.card.interrupt_key} label=" interrupt" />
        </g>
      } else {
        <g direction="row" gap={0}>
          <text fill={ask.card.icon_hl}>{ask.card.icon}</text>
          when let asker = ask.card.asker {
            <text fill="UiAccent">{asker}</text>
          }
          <text fill="UiPromptBar">{ask.card.prompt_text}</text>
          when let step = ask.card.step {
            <text fill="UiMuted">{step.text}</text>
            <text fill="UiAccent">{step.bar}</text>
          }
          when let more = ask.card.more_text {
            <text fill="UiMuted">{more}</text>
          }
        </g>

        when let label = ask.card.label_text {
          <IndentedRow content={label} tone="UiWarn" />
        }

        when let url = ask.card.url_text {
          <IndentedRow content={url} tone="UiPath" />
        }

        when let writing = ask.card.writing_text {
          <g direction="row" gap={0}>
            <text>{"   "}</text>
            <text fill="UiMuted">{"write "}</text>
            <text fill="UiPromptBar">{writing}</text>
            <text fill="UiMuted">{" in the composer, or close it to go back"}</text>
          </g>
        }

        for choice in ask.card.choices key choice.id {
          <g direction="row" gap={0} on:activate={ask.choose(choice.key_label)}>
            <text>{"   "}</text>
            <text fill="UiAccent">{choice.key_label}</text>
            <text>{" "}</text>
            when let check = choice.check_text {
              <text fill="UiAccent">{check}</text>
            }
            <text>{choice.label_text}</text>
            when let description = choice.description_text {
              <text fill="UiMuted">{description}</text>
            }
          </g>
        }

        when let err_text = ask.card.error_text {
          <IndentedRow content={err_text} tone="UiWarn" />
        }

        <g direction="row" gap={0}>
          <text>{"   "}</text>
          <g direction="row" gap={0} on:decline={ask.decline()}>
            <KeyHint shortcut={ask.card.decline_key} label=" decline   " />
          </g>
          <g direction="row" gap={0} on:interrupt={ask.interrupt()}>
            <KeyHint shortcut={ask.card.interrupt_key} label=" interrupt" />
          </g>
        </g>
      }
    </g>
  </buffer>
}
