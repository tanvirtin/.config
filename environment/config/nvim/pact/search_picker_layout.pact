export view SearchPickerLayout(width: Any, height: Number) {
  <window mode="popup" anchor="top_center" width={width} height={height}>
    <g direction="column">
      <pane
        id="input"
        height={1}
        zindex={51}
        focusable={true}
        editable={true}
        cursorline={false}
        number={false}
        relativenumber={false}
        wrap={false}
        winhl="Normal:UiNormal,FloatBorder:UiBorder"
        border={["", "", "", "│", "", "", "", "│"]}
      />
      <pane
        id="list"
        flex={1}
        zindex={50}
        focusable={false}
        modifiable={false}
        cursorline={true}
        number={false}
        relativenumber={false}
        wrap={false}
        winhl="Normal:UiNormal,FloatBorder:UiBorder,CursorLine:UiSelected"
        border={["├", "─", "┤", "│", "╯", "─", "╰", "│"]}
      />
    </g>
  </window>
}
