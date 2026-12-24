local MarkSpec = require('ui.MarkSpec')
local theme = require('agent_ui.transcript.theme')
local keymaps = require('agent_ui.settings.keymaps')

return function(block)
  local out = {}
  local keys = keymaps:get('transcript')

  for row = block.start, block.finish - 2 do
    local line = block.lines[row - block.start + 1] or ''

    MarkSpec.add(out, row, 0, {
      line_hl_group = 'UiSurface',
      end_col = math.min(1, #line),
      virt_text = { { row == block.start and theme.QUEUE_ICON[1] or ' ', 'UiMuted' } },
      virt_text_pos = 'overlay',
    })

    if #line > 2 then MarkSpec.add(out, row, 2, { end_col = #line, hl_group = 'UiMuted' }) end
  end

  MarkSpec.add(out, block.start, 0, {
    virt_text = {
      { '  ' },
      { ' queued ', 'UiSurfaceRaised' },
      { '  ' .. keys.activate .. ' sends it now  ' .. keys.dismiss_queued .. ' dismisses it', 'UiMuted' },
    },
    virt_text_pos = 'eol',
  })

  return out
end
