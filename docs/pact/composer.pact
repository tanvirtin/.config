model ReferenceChip {
  id: Id
  label: Text
  location: Text
}

model QueuedPrompt {
  id: Id
  summary: Text
}

model Draft {
  id: Id
  revision: Number
  destination: Text
  context_label: Text
  placeholder: Text
  text: Text
  failed: Bool
  problem: Text
  references: List<ReferenceChip>
}

model ComposerThread {
  id: Id
  mode: Text
  model: Text
  queue: List<QueuedPrompt>
}

port ComposerPort {
  in draft: Draft
  in thread: ComposerThread
  out retarget(draft_id: Id)
  out cycle_mode(thread_id: Id)
  out choose_model(thread_id: Id)
  out inspect_context(draft_id: Id)
  out reveal(location: Text)
  out remove_reference(draft_id: Id, chip_id: Id)
  out edit_draft(draft_id: Id, text: Text)
  out send(thread_id: Id, draft_id: Id, revision: Number)
  out steer(thread_id: Id, draft_id: Id, revision: Number)
  out cancel_turn(thread_id: Id)
  out withdraw(thread_id: Id, queued_id: Id)
  out dismiss(draft_id: Id)
}

<defs>
  <rect id="composer-box" stroke="#3b4261" rx={4} padding={1} />
</defs>

export component Composer(composer: ComposerPort) {
  <rect style="#composer-box">
    <g direction="column" gap={0}>
      <g direction="row" gap={1}>
        <text fill={theme.accent} font-weight="bold" on:activate={composer.retarget(composer.draft.id)}>{composer.draft.destination}</text>
        <text fill={theme.warn} on:activate={composer.cycle_mode(composer.thread.id)}>{composer.thread.mode}</text>
        <text fill={theme.muted} on:activate={composer.choose_model(composer.thread.id)}>{composer.thread.model}</text>
        <text fill={theme.normal} on:activate={composer.inspect_context(composer.draft.id)}>{composer.draft.context_label}</text>
      </g>

      for chip in composer.draft.references key chip.id {
        <g direction="row" gap={1}>
          <text fill={theme.accent} on:activate={composer.reveal(chip.location)}>{chip.label}</text>
          <text fill={theme.muted} on:activate={composer.remove_reference(composer.draft.id, chip.id)}>Remove</text>
        </g>
      }

      <input
        value={composer.draft.text}
        placeholder={composer.draft.placeholder}
        on:change={composer.edit_draft(composer.draft.id, value)}
        on:submit={composer.send(composer.thread.id, composer.draft.id, composer.draft.revision)}
        on:steer={composer.steer(composer.thread.id, composer.draft.id, composer.draft.revision)}
        on:interrupt={composer.cancel_turn(composer.thread.id)}
        on:dismiss={composer.dismiss(composer.draft.id)}
      />

      when composer.draft.failed {
        <text fill={theme.error}>{composer.draft.problem}</text>
      }

      for queued in composer.thread.queue key queued.id {
        <g direction="row" gap={1}>
          <text fill={theme.muted}>{queued.summary}</text>
          <text fill={theme.warn} on:activate={composer.withdraw(composer.thread.id, queued.id)}>Withdraw</text>
        </g>
      }
    </g>
  </rect>
}
