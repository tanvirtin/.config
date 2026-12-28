model DiagnosticMark {
  id: Id
  glyph: Text
  severity: Text
  message: Text
}

model PresenceVisit {
  id: Id
  label: Text
  session: Id
}

model EditorModel {
  id: Id
  revision: Number
  branch: Text
  path: Text
  modified: Bool
  position: Text
  has_session: Bool
  session_id: Id
  session_label: Text
  fleet_label: Text
  diagnostics: List<DiagnosticMark>
  presence: List<PresenceVisit>
}

model TreeNode {
  id: Id
  name: Text
  state: Text
  selected: Bool
}

model FileTree {
  root: Id
  visible: List<TreeNode>
}

model SymbolReference {
  id: Id
  label: Text
  location: Text
}

model SymbolLens {
  id: Id
  hover: Text
  failed: Bool
  error: Text
  references: List<SymbolReference>
}

port EditorPort {
  in model: EditorModel
  out format_buffer(id: Id, revision: Number)
  out write_buffer(id: Id)
  out open_thread(session_id: Id)
  out switch_sessions()
}

port ExplorerPort {
  in tree: FileTree
  out visit_node(root: Id, node_id: Id)
  out preview_file(node_id: Id)
  out close_explorer()
}

port LensPort {
  in lens: SymbolLens
  out jump_to(location: Text)
  out close_lens(lens_id: Id)
}

export view Editor(editor: EditorPort) {
  <buffer mode="attached" key={editor.model.id}>
    <g
      direction="column"
      gap={0}
      on:format={editor.format_buffer(editor.model.id, editor.model.revision)}
      on:save={editor.write_buffer(editor.model.id)}
    >
      <g direction="row" gap={1}>
        <text fill={theme.accent}>{editor.model.branch}</text>
        <text fill={theme.normal}>{editor.model.path}</text>
        when editor.model.modified {
          <text fill={theme.warn}>[+]</text>
        }
        when editor.model.has_session {
          <text fill={theme.accent} on:activate={editor.open_thread(editor.model.session_id)}>{editor.model.session_label}</text>
        }
        <text fill={theme.muted} on:activate={editor.switch_sessions()}>{editor.model.fleet_label}</text>
        <text fill={theme.muted}>{editor.model.position}</text>
      </g>

      for mark in editor.model.diagnostics key mark.id {
        <g direction="row" gap={1}>
          <text fill={theme.error}>{mark.glyph}</text>
          <text fill={theme.warn}>{mark.message}</text>
        </g>
      }

      for visit in editor.model.presence key visit.id {
        <text fill={theme.accent} on:activate={editor.open_thread(visit.session)}>{visit.label}</text>
      }
    </g>
  </buffer>
}

export view Explorer(explorer: ExplorerPort) {
  <buffer mode="generated" key={explorer.tree.root}>
    <g direction="column" gap={0} on:dismiss={explorer.close_explorer()}>
      for node in explorer.tree.visible key node.id {
        <g
          direction="row"
          gap={1}
          on:activate={explorer.visit_node(explorer.tree.root, node.id)}
          on:preview={explorer.preview_file(node.id)}
        >
          <text fill={if node.selected then theme.accent else theme.normal} font-weight={if node.selected then "bold" else "normal"}>{node.name}</text>
          <text fill={theme.muted}>{node.state}</text>
        </g>
      }
    </g>
  </buffer>
}

export view LanguageLens(lens_port: LensPort) {
  <buffer mode="generated" key={lens_port.lens.id}>
    <g direction="column" gap={0} on:dismiss={lens_port.close_lens(lens_port.lens.id)}>
      <text fill={theme.normal}>{lens_port.lens.hover}</text>
      for ref in lens_port.lens.references key ref.id {
        <text fill={theme.accent} on:activate={lens_port.jump_to(ref.location)}>{ref.label}</text>
      }
      when lens_port.lens.failed {
        <text fill={theme.error}>{lens_port.lens.error}</text>
      }
    </g>
  </buffer>
}
