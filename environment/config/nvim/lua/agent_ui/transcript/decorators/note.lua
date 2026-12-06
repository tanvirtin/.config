local tone = require('ui.tone')
local MarkSpec = require('ui.MarkSpec')
local theme = require('agent_ui.transcript.theme')
local Block = require('agent_ui.transcript.model.Block')

return function(block)
  local out = {}

  if not block.label then return out end

  local good = Block.SETTLED_NOTES[block.label] == true
  local icon = good and theme.TOOL_ICONS.completed or theme.TOOL_ICONS.failed

  local surface = good and 'UiSurface' or tone.surface(block.label == 'error' and tone.ERROR or tone.WARN)

  for index, line in ipairs(block.lines) do
    local row = block.start + index - 1

    MarkSpec.add(out, row, 0, {
      virt_text = { { index == 1 and icon[1] or '  ', icon[2] } },
      virt_text_pos = 'inline',
      line_hl_group = surface,
    })

    if index == 1 then
      MarkSpec.add(out, row, 0, { end_col = #block.label + 1, hl_group = good and 'UiAccent' or 'UiError' })
      MarkSpec.add(
        out,
        row,
        #block.label + 1,
        { end_col = #line, hl_group = block.label == 'error' and 'UiError' or 'UiMuted' }
      )
    elseif block.label == 'error' then
      MarkSpec.add(out, row, 0, { end_col = #line, hl_group = 'UiError' })
    end
  end

  return out
end
