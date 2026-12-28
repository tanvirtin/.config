model LocationEntry {
  id: Id
  item_index: Number
  show_header: Bool
  header: Text
  where: Text
  body: Text
}

model LocationListModel {
  id: Id
  heading: Text
  entries: List<LocationEntry>
}

port LocationListPort {
  in model: LocationListModel
  out open_item(item_index: Number, how: Text)
  out close()
}

export view LocationList(list_port: LocationListPort) {
  <window mode="split" max_height={15}>
    <buffer mode="generated" key={list_port.model.id} filetype="surface_list">
      <key lhs="<CR>" desc="Open" event="open" />
      <key lhs="<2-LeftMouse>" desc="Open" event="open" />
      <key lhs="<C-v>" desc="Open in a vertical split" event="open_vsplit" />
      <key lhs="q" desc="Close" on:press={list_port.close()} />
      <g direction="column" gap={0}>
        <text fill="UiTitle">{list_port.model.heading}</text>
        for entry in list_port.model.entries key entry.id {
          when entry.show_header {
            <text fill="UiPath">{entry.header}</text>
          }
          <g direction="row" gap={0} on:open={list_port.open_item(entry.item_index, "edit")} on:open_vsplit={list_port.open_item(entry.item_index, "vsplit")}>
            <text fill="UiLineNr">{entry.where}</text>
            <text>{entry.body}</text>
          </g>
        }
      </g>
    </buffer>
  </window>
}
