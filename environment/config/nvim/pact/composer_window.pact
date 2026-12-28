export view ComposerWindow(
  inline: Bool = false,
  winbar: Text = "",
  filetype: Text = "agent_ui_composer",
  anchor_win: Number = -1,
  height: Number = 8,
  win_plot: Any = none,
  surface: Any = none
) {
  <window mode={inline ? "floating" : "split"} auto_dismiss={false}>
    <pane
      id="composer"
      buftype="acwrite"
      bufhidden="wipe"
      swapfile={false}
      buflisted={false}
      filetype={filetype}
      editable={true}
      split="below"
      win={anchor_win}
      height={height}
      focus={true}
      winbar={inline ? none : winbar}
      winfixheight={inline ? none : true}
      winpinned={inline ? none : true}
      fillchars="eob: "
      wrap={true}
      smoothscroll={true}
      linebreak={true}
      conceallevel={2}
      concealcursor=""
      number={false}
      relativenumber={false}
      signcolumn="no"
      winhl="Normal:UiComposer,EndOfBuffer:UiComposer"
      win_plot={win_plot}
      surface={surface}
    />
  </window>
}
