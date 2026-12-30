local MarkSpec = require('ui.MarkSpec')
local theme = require('agent_ui.transcript.theme')
local plans = require('agent_ui.transcript.plan_panel')

local ENTRY_PREFIX = #'- [ ] '

local function folded(out, block)
  local progress = plans.progress(block.statuses)
  local done, total = progress.done, progress.total
  local pixels = theme.meter(done, total, progress.width, 'UiAccent')
  local bar = pixels and pixels[1] or { plans.bar(done, total, progress.width), 'UiAccent' }

  MarkSpec.add(out, block.start, 0, {
    virt_text = { { string.format('  %d/%d ', done, total), 'UiMuted' }, bar },
    virt_text_pos = 'eol',
  })

  for index = 1, total do
    MarkSpec.add(out, block.start + index, 0, { conceal_lines = '' })
  end
end

return function(block, ctx)
  local out = {}

  MarkSpec.add(out, block.start, 0, { end_col = #block.lines[1], hl_group = 'UiMuted' })

  if ctx and ctx.plan_open and block.statuses then
    folded(out, block)

    return out
  end

  for index, status in ipairs(block.statuses or {}) do
    local row = block.start + index
    local line = block.lines[index + 1] or ''

    MarkSpec.add(out, row, 0, { end_col = math.min(ENTRY_PREFIX, #line), conceal = '' })
    MarkSpec.add(out, row, 0, { virt_text = { plans.mark(theme.PLAN_ICONS, status) }, virt_text_pos = 'inline' })

    if status == 'completed' then MarkSpec.add(out, row, ENTRY_PREFIX, { end_col = #line, hl_group = 'UiMuted' }) end
  end

  return out
end
