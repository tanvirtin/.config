model GitHunk {
  id: Id
  glyph: Text
  header: Text
  body: Text
}

model GitBufferModel {
  file_id: Id
  revision: Number
  live_gutter: Bool
  show_blame: Bool
  blame_text: Text
  cursor_hunk: Id
  hunks: List<GitHunk>
}

model GitPatchModel {
  id: Id
  filename: Text
  added: Number
  removed: Number
  hunks: List<GitHunk>
}

model StatusEntry {
  id: Id
  state: Text
  path: Text
  selected: Bool
}

model GitSceneModel {
  id: Id
  status: "ready" | "empty" | "unavailable" | "failed"
  message: Text
  file_id: Id
  hunk_id: Id
  revision: Number
  entries: List<StatusEntry>
  patches: List<GitPatchModel>
}

model SkippedFile {
  id: Id
  reason: Text
}

model EditReviewModel {
  id: Id
  plan_id: Id
  revision: Number
  revert_ready: Bool
  confirm_hint: Text
  failed: Bool
  error: Text
  patches: List<GitPatchModel>
  skipped: List<SkippedFile>
}

port GitBufferPort {
  in git: GitBufferModel
  out stage_hunk(file_id: Id, hunk_id: Id, revision: Number)
  out reset_hunk(file_id: Id, hunk_id: Id, revision: Number)
  out stage_buffer(file_id: Id, revision: Number)
  out toggle_blame()
  out toggle_gutter()
}

port GitScenePort {
  in scene: GitSceneModel
  out select_file(scene_id: Id, entry_id: Id)
  out stage_file(file_id: Id, revision: Number)
  out unstage_file(file_id: Id, revision: Number)
  out stage_hunk(file_id: Id, hunk_id: Id, revision: Number)
  out toggle_view(scene_id: Id)
  out dismiss(scene_id: Id)
}

port EditReviewPort {
  in review: EditReviewModel
  out confirm_revert(review_id: Id, plan_id: Id, revision: Number)
  out dismiss(review_id: Id)
}

<defs>
  <rect id="patch-card" stroke="#3b4261" rx={4} padding={1} />
  <circle id="hunk-dot" cx={8} cy={8} r={4} />
</defs>

export component GitPatch(patch: GitPatchModel) {
  <rect style="#patch-card">
    <g direction="column" gap={0}>
      <g direction="row" gap={1}>
        <svg width={2} height={1} viewBox="0 0 16 16" fallback="+">
          <use href="#hunk-dot" fill={theme.added} />
        </svg>
        <text fill={theme.normal} font-weight="bold">{patch.filename}</text>
        <text fill={theme.added}>{patch.added}</text>
        <text fill={theme.error}>{patch.removed}</text>
      </g>
      for hunk in patch.hunks key hunk.id {
        <g direction="column" gap={0}>
          <text fill={theme.accent}>{hunk.header}</text>
          <text fill={theme.normal}>{hunk.body}</text>
        </g>
      }
    </g>
  </rect>
}

export view GitBuffer(git_port: GitBufferPort) {
  <buffer mode="attached" key={git_port.git.file_id}>
    <g
      direction="column"
      gap={0}
      on:stage_hunk={git_port.stage_hunk(git_port.git.file_id, git_port.git.cursor_hunk, git_port.git.revision)}
      on:reset_hunk={git_port.reset_hunk(git_port.git.file_id, git_port.git.cursor_hunk, git_port.git.revision)}
      on:stage_buffer={git_port.stage_buffer(git_port.git.file_id, git_port.git.revision)}
      on:toggle_blame={git_port.toggle_blame()}
      on:toggle_gutter={git_port.toggle_gutter()}
    >
      when git_port.git.live_gutter {
        for hunk in git_port.git.hunks key hunk.id {
          <text fill={theme.added}>{hunk.glyph}</text>
        }
      }
      when git_port.git.show_blame {
        <text fill={theme.muted}>{git_port.git.blame_text}</text>
      }
    </g>
  </buffer>
}

export view GitScene(git_scene: GitScenePort) {
  state layout: Text = "unified"

  <buffer mode="generated" key={git_scene.scene.id}>
    <g
      direction="column"
      gap={1}
      on:stage={git_scene.stage_file(git_scene.scene.file_id, git_scene.scene.revision)}
      on:unstage={git_scene.unstage_file(git_scene.scene.file_id, git_scene.scene.revision)}
      on:stage_hunk={git_scene.stage_hunk(git_scene.scene.file_id, git_scene.scene.hunk_id, git_scene.scene.revision)}
      on:toggle_view={layout = if layout == "unified" then "split" else "unified"}
      on:dismiss={git_scene.dismiss(git_scene.scene.id)}
    >
      when git_scene.scene.status == "failed" {
        <text fill={theme.error}>{git_scene.scene.message}</text>
      } else {
        <g direction="column" gap={0}>
          for entry in git_scene.scene.entries key entry.id {
            <g direction="row" gap={1} on:activate={git_scene.select_file(git_scene.scene.id, entry.id)}>
              <text fill={theme.warn}>{entry.state}</text>
              <text fill={if entry.selected then theme.accent else theme.normal} font-weight={if entry.selected then "bold" else "normal"}>{entry.path}</text>
            </g>
          }
          for patch in git_scene.scene.patches key patch.id {
            <GitPatch patch={patch} />
          }
        </g>
      }
    </g>
  </buffer>
}

export view EditReview(edit_review: EditReviewPort) {
  <buffer mode="generated" key={edit_review.review.id}>
    <g direction="column" gap={1} on:dismiss={edit_review.dismiss(edit_review.review.id)}>
      when edit_review.review.failed {
        <text fill={theme.error}>{edit_review.review.error}</text>
      } else {
        <g direction="column" gap={0}>
          for patch in edit_review.review.patches key patch.id {
            <GitPatch patch={patch} />
          }
          for skipped in edit_review.review.skipped key skipped.id {
            <text fill={theme.warn}>{skipped.reason}</text>
          }
          when edit_review.review.revert_ready {
            <text
              fill={theme.error}
              font-weight="bold"
              on:confirm={edit_review.confirm_revert(edit_review.review.id, edit_review.review.plan_id, edit_review.review.revision)}
            >
              {edit_review.review.confirm_hint}
            </text>
          }
        </g>
      }
    </g>
  </buffer>
}
