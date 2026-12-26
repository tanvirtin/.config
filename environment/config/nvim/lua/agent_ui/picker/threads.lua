local lazy = require('core.lazy')

local client = lazy('agent_ui.client')
local mail = lazy('agent_ui.types.mail')
local EVENT = require('agent_ui.types.events').KIND

local threads = {}

function threads.mail_in(session)
  local out = {}

  for i, event in ipairs(session.history) do
    if event.kind == EVENT.prompt then
      local message_parts = mail.parse(event.text)
      local from, body = message_parts and message_parts.from, message_parts and message_parts.body

      if from then
        out[#out + 1] = { from = from, to = session.key, text = body, at = session.times[i] or 0, order = i }
      end
    end
  end

  return out
end

function threads.of(session, sessions)
  local by_peer, list = {}, {}

  for _, other in ipairs(sessions or client.sessions(session.dir)) do
    for _, message in ipairs(threads.mail_in(other)) do
      local peer = message.to == session.key and message.from or message.from == session.key and message.to or nil

      if peer and peer ~= session.key then
        local thread = by_peer[peer]

        if not thread then
          thread = { peer = peer, messages = {}, latest = 0 }
          by_peer[peer] = thread
          list[#list + 1] = thread
        end

        thread.messages[#thread.messages + 1] = message
        thread.latest = math.max(thread.latest, message.at)
      end
    end
  end

  for _, thread in ipairs(list) do
    table.sort(thread.messages, function(a, b)
      if a.at ~= b.at then return a.at < b.at end
      if a.to ~= b.to then return a.to < b.to end

      return a.order < b.order
    end)
  end

  table.sort(list, function(a, b)
    if a.latest ~= b.latest then return a.latest > b.latest end

    return a.peer < b.peer
  end)

  return list
end

return threads
