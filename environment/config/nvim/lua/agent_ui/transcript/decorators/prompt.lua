local MarkSpec = require('ui.MarkSpec')
local theme = require('agent_ui.transcript.theme')

return function(block)
  local out = {}

  for row = block.start, block.finish - 2 do
    local line = block.lines[row - block.start + 1] or ''

    MarkSpec.add(out, row, 0, {
      line_hl_group = 'UiSurface',
      end_col = math.min(1, #line),
      virt_text = {
        { row == block.start and (block.from and theme.MAIL_ICON or theme.PROMPT_ICON) or ' ', 'UiPromptBar' },
      },
      virt_text_pos = 'overlay',
    })

    local selection = block.selections and row >= block.start + #block.lines - block.selections

    if #line > 2 then
      MarkSpec.add(out, row, 2, { end_col = #line, hl_group = selection and 'UiPath' or 'UiPromptText' })
    end
  end

  local badges = { { '  ' } }

  if block.from then badges[#badges + 1] = { ' from ' .. block.from .. ' ', 'UiSurfaceRaised' } end

  if block.lead then
    if #badges > 1 then badges[#badges + 1] = { ' ' } end
    badges[#badges + 1] = { ' swarm lead ', 'UiSurfaceRaised' }
  end

  if block.steered then
    if #badges > 1 then badges[#badges + 1] = { ' ' } end
    badges[#badges + 1] = { block.steer_waiting and ' steer waiting ' or ' steered ', 'UiSurfaceRaised' }
  end

  if #badges > 1 then MarkSpec.add(out, block.start, 0, { virt_text = badges, virt_text_pos = 'eol' }) end

  return out
end
