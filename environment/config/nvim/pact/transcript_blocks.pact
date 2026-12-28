export view FoldLine(kind: Text, rails: Text, more_glyph: Text, summary: Text) {
  <svg>
    <text>
      <tspan fill="UiMuted">{rails}</tspan>
      when kind == "fleet" {
        <tspan fill="UiMuted">{summary}</tspan>
      } else {
        <tspan fill="UiMuted">{format("%s %s", more_glyph, summary)}</tspan>
      }
    </text>
  </svg>
}

export view TitleBlock(title: Text) {
  <svg>
    <text>{format("# %s", title)}</text>
  </svg>
}

export view GroupHeader(label: Text) {
  <svg>
    <text>{format("-> %s", label)}</text>
  </svg>
}

export view CollapsedBanner(count: Number, separator: Text, activate_key: Text) {
  <svg>
    when count == 1 {
      <text>{format("1 earlier turn%s%s to show", separator, activate_key)}</text>
    } else {
      <text>{format("%d earlier turns%s%s to show", count, separator, activate_key)}</text>
    }
  </svg>
}
