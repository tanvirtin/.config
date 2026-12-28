model FoldLineModel {
  id: Id
  kind: "summary" | "fleet"
  rails: Text
  more_glyph: Text
  summary: Text
}

model TitleBlockModel {
  id: Id
  title: Text
}

model GroupHeaderModel {
  id: Id
  label: Text
}

model CollapsedBannerModel {
  id: Id
  count: Number
  separator: Text
  activate_key: Text
}

port FoldLinePort {
  in model: FoldLineModel
}

port TitleBlockPort {
  in model: TitleBlockModel
}

port GroupHeaderPort {
  in model: GroupHeaderModel
}

port CollapsedBannerPort {
  in model: CollapsedBannerModel
}

export view FoldLine(fold: FoldLinePort) {
  <buffer mode="generated" key={fold.model.id}>
    <g direction="row" gap={0}>
      <text fill="UiMuted">{fold.model.rails}</text>
      when fold.model.kind == "fleet" {
        <text fill="UiMuted">{fold.model.summary}</text>
      } else {
        <text fill="UiMuted">{format("%s %s", fold.model.more_glyph, fold.model.summary)}</text>
      }
    </g>
  </buffer>
}

export view TitleBlock(block: TitleBlockPort) {
  <buffer mode="generated" key={block.model.id}>
    <text>{format("# %s", block.model.title)}</text>
  </buffer>
}

export view GroupHeader(block: GroupHeaderPort) {
  <buffer mode="generated" key={block.model.id}>
    <text>{format("-> %s", block.model.label)}</text>
  </buffer>
}

export view CollapsedBanner(block: CollapsedBannerPort) {
  <buffer mode="generated" key={block.model.id}>
    when block.model.count == 1 {
      <text>{format("1 earlier turn%s%s to show", block.model.separator, block.model.activate_key)}</text>
    } else {
      <text>{format("%d earlier turns%s%s to show", block.model.count, block.model.separator, block.model.activate_key)}</text>
    }
  </buffer>
}
