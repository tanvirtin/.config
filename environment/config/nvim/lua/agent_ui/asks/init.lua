local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local client = lazy('agent_ui.client')
local object = lazy('core.utils.object')
local NOTICE = require('agent_ui.types.events').NOTICE

local asks = {}

asks.KEYS = { '1', '2', '3', '4', '5', '6', '7', '8', '9' }

local open = setmetatable({}, { __mode = 'k' })

asks.MAX_HOPS = 8

function asks.get_holders(session)
  local holders, seen = { session }, { [session] = true }
  local key = session.parent

  for _ = 1, asks.MAX_HOPS do
    local parent = key and client.session(key)

    if not parent or seen[parent] then break end

    holders[#holders + 1] = parent
    seen[parent] = true
    key = parent.parent
  end

  return holders
end

function asks.asks_of(session)
  return object.filter(function(prompt)
    return prompt:is_open()
  end, open[session] or {})
end

function asks.add(session, prompt)
  open[session] = open[session] or {}
  table.insert(open[session], prompt)

  return asks
end

function asks.forget(session, prompt)
  local list = open[session]

  if not list then return asks end

  for i, candidate in ipairs(list) do
    if candidate == prompt then
      table.remove(list, i)
      break
    end
  end

  if #list == 0 then open[session] = nil end

  return asks
end

function asks.first(session)
  return asks.asks_of(session)[1]
end

function asks.choice(session, key)
  local pending = asks.first(session)

  return { choice = pending and pending:choice(key), pending = pending }
end

function asks.answer(session, key)
  local pending = asks.first(session)

  if pending == nil then return { answer = false } end

  return { answer = pending:answer(key), pending = pending }
end

function asks.changed(session)
  Timer.schedule(function()
    client.notify(session, { kind = NOTICE.waiting })
  end)
end

return asks
