local lazy = require('core.lazy')

local text = lazy('core.text')
local asks = lazy('agent_ui.asks')
local list = lazy('core.utils.list')
local theme = lazy('agent_ui.transcript.theme')
local session_types = lazy('agent_ui.types.session')

local header = {}

function header.add_hint(chunks, key, label)
  chunks[#chunks + 1] = { key, 'UiAccent' }
  chunks[#chunks + 1] = { ' ' .. label .. '  ', 'UiMuted' }
end

function header.build(session, chips, answering, anchored)
  local chunks = {}
  if not anchored then
    chunks[1] = { ' ' .. session.key .. ' ' .. session_types.label(session) .. ' ', 'UiTitle' }
    local mode = session:mode()
    if mode then chunks[#chunks + 1] = { theme.MODE_FORMAT:format(mode.name or mode.id) .. ' ', 'UiAccent' } end
  end

  list.extend(chunks, chips)
  if #session.queue > 0 then
    chunks[#chunks + 1] = { string.format('%s%d queued ', theme.QUEUE_ICON[1], #session.queue), 'UiMuted' }
  end

  if session.external then chunks[#chunks + 1] = { '⇄ also driven elsewhere: sending forks it ', 'UiWarn' } end

  if answering then
    chunks[#chunks + 1] = { theme.WAITING_ICON[1] .. 'answering: ' .. answering .. ' ', 'UiWarn' }
  elseif #asks.asks_of(session) > 0 then
    chunks[#chunks + 1] = { theme.WAITING_ICON[1] .. 'answer in the transcript ', 'UiWarn' }
  end

  return chunks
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
