local lazy = require('core.lazy')

local Timer = require('core.Timer')
local fs = require('core.system.fs')
local Object = require('core.Object')
local events = require('agent_ui.types.events')
local agent_log = require('agent_ui.session.agent_log')

local console = lazy('core.console')

local K = events.KIND

local BackgroundAgents = Object:extend()

BackgroundAgents.POLL_MS = 500

BackgroundAgents.IDLE_MS = 3000

BackgroundAgents.STALL_MS = 600000

BackgroundAgents.MAX_CALLS = 200

function BackgroundAgents:constructor(session)
  return { session = session, agents = {}, order = {}, timer = Timer() }
end

function BackgroundAgents:_status(agent, status)
  self.session:emit(events.new({ kind = K.tool_update, id = agent.tool, status = status }))
end

function BackgroundAgents:_emit_child(agent, fields)
  fields.parent = agent.tool

  self.session:emit(events.new(fields))
end

function BackgroundAgents:_call(agent, item)
  agent.pending[item.id] = true
  agent.role = 'assistant'

  if agent.calls >= BackgroundAgents.MAX_CALLS then return end

  agent.calls = agent.calls + 1

  local id = agent.id .. ':' .. item.id

  agent.emitted[item.id] = id

  self:_emit_child(agent, {
    kind = K.tool_call,
    id = id,
    name = item.name,
    input = item.input,
    status = events.TOOL_STATUS.in_progress,
  })
end

function BackgroundAgents:_result(agent, item)
  agent.pending[item.id] = nil
  agent.role = 'user'

  local id = agent.emitted[item.id]

  if not id then return end

  self:_emit_child(agent, {
    kind = K.tool_update,
    id = id,
    status = item.failed and events.TOOL_STATUS.failed or events.TOOL_STATUS.completed,
  })
end

function BackgroundAgents:_flush(agent, held)
  if not held.text then return end

  self:_emit_child(agent, { kind = K.message, text = held.text })

  held.text = nil
end

function BackgroundAgents:_entry(agent, entry, held)
  for _, item in ipairs(entry.items) do
    if entry.role == 'assistant' and item.kind == 'text' then
      held.text = item.text
      agent.role = 'assistant'
    elseif entry.role == 'assistant' and item.kind == 'tool_use' then
      self:_flush(agent, held)
      self:_call(agent, item)
    elseif item.kind == 'tool_result' then
      self:_result(agent, item)
    elseif entry.role == 'user' then
      agent.role = 'user'
    end
  end

  if #entry.items == 0 and entry.role == 'assistant' then agent.role = 'assistant' end
end

function BackgroundAgents:_ingest(agent, lines)
  local held = {}

  for _, line in ipairs(lines) do
    local entry = line ~= '' and agent_log.parse(line) or nil

    if entry then self:_entry(agent, entry, held) end
  end

  self:_flush(agent, held)
end

function BackgroundAgents:_read(agent)
  local read = fs.read_from(agent.path, agent.offset)
  local chunk, offset = read.chunk, read.offset

  if chunk == nil then return end

  if offset - #chunk < agent.offset then agent.buffer = '' end

  agent.offset = offset

  if chunk == '' then return end

  agent.grew = Timer.now()

  local rendered = agent_log.split(agent.buffer, chunk)
  local lines, rest = rendered.lines, rendered.remainder

  agent.buffer = rest

  self:_ingest(agent, lines)
end

function BackgroundAgents:_done(agent, now)
  local quiet = now - agent.grew

  if quiet >= BackgroundAgents.STALL_MS then return true end

  return agent.role == 'assistant' and next(agent.pending) == nil and quiet >= BackgroundAgents.IDLE_MS
end

function BackgroundAgents:_finish(agent)
  if not agent.active then return end

  agent.active = false

  self:_status(agent, events.TOOL_STATUS.completed)
end

function BackgroundAgents:poll(agent)
  local ok, err = pcall(self._read, self, agent)

  if not ok then
    console.warn('Agent: a background agent could not be followed: ' .. tostring(err))
    agent.active = false

    return self:_status(agent, events.TOOL_STATUS.completed)
  end

  if self:_done(agent, Timer.now()) then self:_finish(agent) end
end

function BackgroundAgents:following()
  for _, agent in ipairs(self.order) do
    if agent.active then return true end
  end

  return false
end

function BackgroundAgents:tools()
  local active = {}

  for _, agent in ipairs(self.order) do
    if agent.active then active[agent.tool] = true end
  end

  return active
end

function BackgroundAgents:stop()
  self.timer:close()

  for _, agent in ipairs(self.order) do
    agent.active = false
  end

  return self
end

function BackgroundAgents:tick()
  if self.session.state == 'closed' then return self:stop() end
  if self.session:loading() then return end

  for _, agent in ipairs(self.order) do
    if agent.active then self:poll(agent) end
  end

  if not self:following() then self.timer:stop() end
end

function BackgroundAgents:_run()
  for _, agent in ipairs(self.order) do
    if agent.active then self:poll(agent) end
  end

  if self:following() and not self.timer:is_active() then
    self.timer:every(BackgroundAgents.POLL_MS, function()
      self:tick()
    end)
  end
end

function BackgroundAgents:_start(id, tool, path)
  local agent = {
    id = id,
    tool = tool,
    path = path,
    offset = 0,
    buffer = '',
    pending = {},
    emitted = {},
    calls = 0,
    role = nil,
    grew = Timer.now(),
    active = true,
  }

  self.agents[id] = agent
  self.order[#self.order + 1] = agent

  self:_status(agent, events.TOOL_STATUS.in_progress)
  self:_run()

  return agent
end

function BackgroundAgents:_adopt(id, tool)
  local last = self.order[#self.order]

  if not last then return end

  return self:_start(id, tool, agent_log.sibling(last.path, id))
end

function BackgroundAgents:resume(agent)
  if agent.active then return agent end

  agent.active = true
  agent.role = nil
  agent.grew = Timer.now()

  self:_status(agent, events.TOOL_STATUS.in_progress)
  self:_run()

  return agent
end

function BackgroundAgents:scan(event)
  if event.parent or not events.TOOL[event.kind] then return end

  local output = event.output

  if type(output) ~= 'string' or output == '' or self.session:loading() then return end

  local opened = agent_log.launch(output)
  local id, path = opened and opened.id, opened and opened.path
  local resumed = agent_log.resumed(output)
  local known = self.agents[resumed or id]

  if known and event.id ~= known.tool then return self:resume(known) end
  if known then return end
  if id then return self:_start(id, event.id, path) end
  if resumed then return self:_adopt(resumed, event.id) end
end

return BackgroundAgents
