local lazy = require('core.lazy')

local vex = require('ui.vex')
local text = lazy('core.text')
local asks = lazy('agent_ui.asks')
local theme = lazy('agent_ui.transcript.theme')
local session_types = lazy('agent_ui.types.session')

local header = {}

function header.add_hint(chunks, key, label)
  chunks[#chunks + 1] = { key, 'UiAccent' }
  chunks[#chunks + 1] = { ' ' .. label .. '  ', 'UiMuted' }
end

function header.build(session, chips, answering, anchored)
  local mode = not anchored and session:mode() or nil
  local chip_items = {}
  for _, chip in ipairs(chips or {}) do
    chip_items[#chip_items + 1] = {
      text = tostring(chip[1] or ''),
      hl = chip[2] or 'UiChip',
    }
  end

  local queued = #(session.queue or {})
  local show_waiting = not answering and #asks.asks_of(session) > 0
  local mod, err = vex.get_module('agent_ui.composer.bar')
  if err then error(err) end

  local plan = mod.build_composer_bar(
    not anchored and (' ' .. session.key .. ' ' .. session_types.label(session) .. ' ') or nil,
    mode and (theme.MODE_FORMAT:format(mode.name or mode.id) .. ' ') or nil,
    chip_items,
    queued > 0 and string.format('%s%d queued ', theme.QUEUE_ICON[1], queued) or nil,
    not not session.external,
    answering and (theme.WAITING_ICON[1] .. 'answering: ' .. answering .. ' ') or nil,
    show_waiting and (theme.WAITING_ICON[1] .. 'answer in the transcript ') or nil
  )

  if plan.lines[1] == '' then return {} end

  return vex.build_chunks(plan)[1]
end

function header.encode(chunk)
  return '%#' .. chunk[2] .. '#' .. chunk[1]:gsub('%%', '%%%%') .. '%*'
end

function header.render_bar(chunks, hints, stats, width)
  local parts = {}
  local used = text.width(stats)
  for _, chunk in ipairs(chunks) do
    parts[#parts + 1] = header.encode(chunk)
    used = used + text.width(chunk[1])
  end

  for i = 1, #hints, 2 do
    local key, label = hints[i], hints[i + 1]
    used = used + text.width(key[1]) + text.width(label[1])
    if used > width then break end
    parts[#parts + 1] = header.encode(key)
    parts[#parts + 1] = header.encode(label)
  end

  parts[#parts + 1] = '%=%<'
  if stats ~= '' then parts[#parts + 1] = header.encode({ stats, 'UiMuted' }) end
  return table.concat(parts)
end

return header
