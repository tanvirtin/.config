local lazy = require('core.lazy')
local compact = require('compact')
local str = lazy('core.utils.str')

local Timer = lazy('core.Timer')
local vt = lazy('core.system.vt')
local Object = lazy('core.Object')
local settings = lazy('agent_ui.settings.wake')

local Watch = Object:extend()

Watch.KIND = { subagent = 'subagent', tool = 'tool' }
Watch.LABEL = { subagent = 'subagent', tool = 'tool' }
Watch.STATE = { idle = 'idle', scheduled = 'scheduled', firing = 'firing' }

function Watch:constructor(session)
  return {
    session = session,
    state = Watch.STATE.idle,
    items = {},
    pending = {},
    wakes = 0,
    generation = 0,
  }
end

function Watch:_key(kind, id)
  return kind .. ':' .. id
end

function Watch:_text(items)
  local limit = settings:get('max_items')
  local preview = settings:get('preview')
  local lines = {}

  if #items == 1 then
    lines[#lines + 1] = string.format(
      '[agent_ui] the %s you left running finished after your last turn:',
      Watch.LABEL[items[1].kind] or 'work'
    )
  else
    lines[#lines + 1] = string.format('[agent_ui] %d items you left running finished after your last turn:', #items)
  end

  for i = 1, math.min(#items, limit) do
    local item = items[i]
    local detail = item.kind == Watch.KIND.subagent and item.stop or item.status
    local body = compact.line(str.trim((item.summary or vt.plain(item.output or '')):gsub('%s+', ' ')), preview)
    local label = compact.line(item.title or item.name or item.id or '?', 60)

    lines[#lines + 1] = string.format(
      '- %s "%s"%s%s',
      Watch.LABEL[item.kind] or 'item',
      label,
      detail and (' (' .. detail .. ')') or '',
      body ~= '' and (': ' .. body) or ''
    )
  end

  if #items > limit then lines[#lines + 1] = string.format('- (+%d more)', #items - limit) end

  lines[#lines + 1] = 'Their output is in the transcript. Carry on from where the turn ended.'

  return table.concat(lines, '\n')
end

function Watch:_fire()
  if self.state == Watch.STATE.firing or #self.pending == 0 then return end
  if not settings:get('enabled') then return end

  local session = self.session
  if session:loading() or session.state == 'closed' then return end

  while #self.pending > 0 and self.wakes < settings:get('max') do
    local items = self.pending
    local text = self:_text(items)

    self.pending = {}
    self.wakes = self.wakes + 1
    self.state = Watch.STATE.firing

    local ok, err = pcall(session.enqueue, session, text, nil, { wake = true })
    self.state = Watch.STATE.idle
    if not ok then error(err, 0) end
  end
end

function Watch:_schedule()
  if self.state ~= Watch.STATE.idle then return end

  self.state = Watch.STATE.scheduled
  local generation = self.generation

  Timer.defer(settings:get('settle_ms'), function()
    if generation ~= self.generation then return end

    self.state = Watch.STATE.idle
    self:_fire()
  end)
end

function Watch:open(kind, id, fields)
  if not settings:get('enabled') then return end
  if kind == Watch.KIND.tool and not settings:get('tools') then return end

  local name = self:_key(kind, id)
  local item = self.items[name]

  if not item then
    item = { kind = kind, id = id }
    self.items[name] = item
  end

  for field, value in pairs(fields or {}) do
    if value ~= nil then item[field] = value end
  end

  return item
end

function Watch:settle(kind, id, fields)
  local name = self:_key(kind, id)
  local item = self.items[name]

  if not item or item.settled then return end

  for field, value in pairs(fields or {}) do
    if value ~= nil then item[field] = value end
  end

  item.settled = true
  self.items[name] = nil

  if item.armed then
    self.pending[#self.pending + 1] = item
    self:_schedule()
  end
end

function Watch:turn_ended(reason)
  if reason == 'cancelled' or reason == 'error' then
    self.items = {}
    return
  end

  for _, item in pairs(self.items) do
    if not item.settled then item.armed = true end
  end
end

function Watch:prompted(opts)
  if not (opts and opts.wake) then self.wakes = 0 end
end

function Watch:clear()
  self.items = {}
  self.pending = {}
  self.wakes = 0
  self.state = Watch.STATE.idle
  self.generation = self.generation + 1
end

function Watch:waiting()
  return #self.pending
end

return Watch
