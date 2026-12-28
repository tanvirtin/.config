export view SessionPickerLayout(width: Number, height: Number) {
  <window mode="popup" anchor="center" width={width} height={height}>
    <g direction="column">
      <pane
        id="title"
        height={1}
        focusable={false}
        modifiable={false}
        cursorline={false}
        number={false}
        relativenumber={false}
        wrap={false}
        winhl="Normal:UiNormal"
      />
      <pane
        id="input"
        height={2}
        focusable={true}
        editable={true}
        cursorline={false}
        number={false}
        relativenumber={false}
        wrap={false}
        statuscolumn=" "
        winhl="Normal:UiNormal,LineNr:UiNormal,FloatBorder:UiArtifactBorder"
        border={["", "", "", "", "", "─", "", ""]}
      />
      <g direction="row" flex={1}>
        <pane
          id="list"
          flex={3}
          focusable={true}
          modifiable={false}
          cursorline={true}
          number={false}
          relativenumber={false}
          wrap={false}
          winhl="Normal:UiNormal,CursorLine:UiSelected"
        />
        <pane
          id="preview"
          flex={2}
          focusable={false}
          modifiable={false}
          filetype="agent_ui"
          cursorline={false}
          number={false}
          relativenumber={false}
          wrap={true}
          linebreak={true}
          breakindent={true}
          breakindentopt="list:-1"
          list={false}
          conceallevel={2}
          concealcursor="nvic"
          fillchars="fold: ,eob: "
          statuscolumn=" "
          winhl="Normal:UiNormal,LineNr:UiNormal,EndOfBuffer:UiNormal,FloatBorder:UiArtifactBorder"
          border={["", "", "", "", "", "", "", "│"]}
        />
      </g>
      <pane
        id="footer"
        height={2}
        focusable={false}
        modifiable={false}
        cursorline={false}
        number={false}
        relativenumber={false}
        wrap={false}
        winhl="Normal:UiNormal,FloatBorder:UiArtifactBorder"
        border={["", "─", "", "", "", "", "", ""]}
      />
    </g>
  </window>
}
