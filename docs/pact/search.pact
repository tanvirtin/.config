model SearchItem {
  id: Id
  label: Text
  description: Text
  selected: Bool
}

model SearchModel {
  id: Id
  title: Text
  prompt: Text
  query: Text
  generation: Number
  selection: Id
  has_selection: Bool
  loading: Bool
  failed: Bool
  empty: Bool
  error: Text
  hints: Text
  page: List<SearchItem>
}

model ResultList {
  id: Id
  title: Text
  items: List<SearchItem>
}

port SearchPort {
  in picker: SearchModel
  out update_query(picker_id: Id, query: Text)
  out choose_result(picker_id: Id, item_id: Id, generation: Number, open_mode: Text)
  out compose_about(picker_id: Id, item_id: Id, generation: Number)
  out send_to_list(picker_id: Id, generation: Number)
  out previous_result(picker_id: Id)
  out next_result(picker_id: Id)
  out close_search(picker_id: Id)
}

port ResultListPort {
  in results: ResultList
  out open_result(list_id: Id, item_id: Id, open_mode: Text)
  out close_list(list_id: Id)
}

export component SearchResult(item: SearchItem) {
  <g direction="row" gap={1}>
    <text fill={if item.selected then theme.accent else theme.normal} font-weight={if item.selected then "bold" else "normal"}>{item.label}</text>
    <text fill={theme.muted}>{item.description}</text>
  </g>
}

export view Search(search: SearchPort) {
  <buffer mode="generated" key={search.picker.id}>
    <g
      direction="column"
      gap={0}
      on:previous={search.previous_result(search.picker.id)}
      on:next={search.next_result(search.picker.id)}
      on:split={search.choose_result(search.picker.id, search.picker.selection, search.picker.generation, "split")}
      on:vsplit={search.choose_result(search.picker.id, search.picker.selection, search.picker.generation, "vsplit")}
      on:send_to_list={search.send_to_list(search.picker.id, search.picker.generation)}
      on:compose={search.compose_about(search.picker.id, search.picker.selection, search.picker.generation)}
      on:dismiss={search.close_search(search.picker.id)}
    >
      <text fill={theme.accent} font-weight="bold">{search.picker.title}</text>
      <input
        value={search.picker.query}
        placeholder={search.picker.prompt}
        on:change={search.update_query(search.picker.id, value)}
        on:submit={search.choose_result(search.picker.id, search.picker.selection, search.picker.generation, "edit")}
      />

      when search.picker.loading {
        <text fill={theme.muted}>Searching…</text>
      }
      when search.picker.failed {
        <text fill={theme.warn}>{search.picker.error}</text>
      }
      when search.picker.empty {
        <text fill={theme.muted}>No matches</text>
      }

      for item in search.picker.page key item.id {
        <g
          direction="row"
          gap={1}
          on:activate={search.choose_result(search.picker.id, item.id, search.picker.generation, "edit")}
        >
          <SearchResult item={item} />
        </g>
      }

      <text fill={theme.muted}>{search.picker.hints}</text>
    </g>
  </buffer>
}

export view SearchList(list_port: ResultListPort) {
  <buffer mode="generated" key={list_port.results.id}>
    <g direction="column" gap={0} on:dismiss={list_port.close_list(list_port.results.id)}>
      <text fill={theme.accent} font-weight="bold">{list_port.results.title}</text>
      for item in list_port.results.items key item.id {
        <g
          direction="row"
          gap={1}
          on:activate={list_port.open_result(list_port.results.id, item.id, "edit")}
          on:vsplit={list_port.open_result(list_port.results.id, item.id, "vsplit")}
        >
          <SearchResult item={item} />
        </g>
      }
    </g>
  </buffer>
}
