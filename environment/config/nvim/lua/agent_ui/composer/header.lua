local lazy = require('core.lazy')

local text = lazy('core.text')
local asks = lazy('agent_ui.asks')
local pact_render = require('ui.pact.render')
local theme = lazy('agent_ui.transcript.theme')
local session_types = lazy('agent_ui.types.session')
local composer_bar = require('ui.pact.gen.composer_bar')

local header = {}

function header.add_hint(chunks, key, label)
  chunks[#chunks + 1] = { key, 'UiAccent' }
  chunks[#chunks + 1] = { ' ' .. label .. '  ', 'UiMuted' }
end

function header.build(session, chips, answering, anchored)
  local mode = not anchored and session:mode() or nil
  local chip_items = {}
  for index, chip in ipairs(chips or {}) do
    chip_items[#chip_items + 1] = {
      id = tostring(index),
      text = tostring(chip[1] or ''),
      has_hl = chip[2] ~= nil,
      hl = chip[2] or 'UiChip',
    }
  end

  local queued = #(session.queue or {})
  local has_waiting = not answering and #asks.asks_of(session) > 0
  local projected, err = pact_render.build_view(composer_bar.ComposerBar, {
    initial_ports = {
      bar = {
        model = {
          id = tostring(session.key or 'composer'),
          has_session = not anchored,
          session_label = not anchored and (' ' .. session.key .. ' ' .. session_types.label(session) .. ' ') or '',
          has_mode = mode ~= nil,
          mode_label = mode and (theme.MODE_FORMAT:format(mode.name or mode.id) .. ' ') or '',
          chips = chip_items,
          has_queue = queued > 0,
          queue_label = queued > 0 and string.format('%s%d queued ', theme.QUEUE_ICON[1], queued) or '',
          has_external = session.external == true,
          has_answering = answering ~= nil,
          answering_label = answering and (theme.WAITING_ICON[1] .. 'answering: ' .. answering .. ' ') or '',
          has_waiting = has_waiting,
          waiting_label = has_waiting and (theme.WAITING_ICON[1] .. 'answer in the transcript ') or '',
          has_spacer = false,
          hints = {},
        },
      },
    },
  })
  if err then error(err) end

  if projected.plan.lines[1] == '' then return {} end

  return pact_render.build_chunks(projected.plan)[1]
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
