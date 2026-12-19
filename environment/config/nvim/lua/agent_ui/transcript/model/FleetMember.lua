local compact = require('compact')
local str = require('core.utils.str')
local list = require('core.utils.list')
local dataclass = require('core.dataclass')
local object = require('core.utils.object')
local events = require('agent_ui.types.events')
local terminals = require('agent_ui.transcript.model.terminals')
local tool_label = require('agent_ui.transcript.model.tool_label')

local K = events.KIND

local STATE =
  dataclass.enum({ 'starting', 'queued', 'idle', 'working', 'waiting', 'done', 'failed', 'cancelled', 'gone' })

local STRING, NUMBER = { type = 'string' }, { type = 'number' }

local FleetMember = dataclass.define('FleetMember', {
  key = { type = 'string', required = true },
  state = { type = 'string', required = true, enum = STATE },
  agent = STRING,
  model = STRING,
  tool = STRING,
  preview = STRING,
  result = STRING,
  reply = STRING,
  error = STRING,
  ask = STRING,
  cost = NUMBER,
  started = NUMBER,
  finished = NUMBER,
  digest = STRING,
})

FleetMember.STATE = STATE

FleetMember.LIVE = { [STATE.starting] = true, [STATE.queued] = true, [STATE.working] = true, [STATE.waiting] = true }

FleetMember.SETTLED = { [STATE.done] = true, [STATE.failed] = true, [STATE.cancelled] = true }

FleetMember.RESULT_WIDTH = 60

local FAILED = { refusal = true, error = true, max_tokens = true, max_turn_requests = true }

local function scan(history)
  local found = { tools = {}, order = {} }

  for i = #history, 1, -1 do
    local event = history[i]

    if not event.parent then
      if event.kind == K.prompt or event.kind == K.user then
        found.prompt = found.prompt or i
        break
      elseif event.kind == K.stop and not found.stop then
        found.stop = i
      elseif event.kind == K.error and not found.error then
        found.error = i
      elseif event.kind == K.message and not found.message then
        found.message = i
      elseif events.TOOL[event.kind] and event.id then
        local state = found.tools[event.id]

        if not state then
          state = { input = {} }
          found.tools[event.id] = state
          table.insert(found.order, 1, event.id)
        end

        for _, field in ipairs({ 'name', 'title', 'status', 'locations' }) do
          if state[field] == nil and event[field] ~= nil then state[field] = event[field] end
        end

        if event.input then state.input = object.extend(event.input, state.input) end

        if event.terminals then
          state.terminal_updates = state.terminal_updates or {}
          state.terminal_updates[#state.terminal_updates + 1] = event.terminals
        end
      end
    end
  end

  return found
end

local function terminal_preview(history, id, groups)
  if not groups then return nil end

  local updates = {}

  for i = #groups, 1, -1 do
    list.extend(updates, groups[i])
  end

  local terminal = terminals.of(history, id, updates)
  local lines = terminal:render()

  for i = #(lines or {}), 1, -1 do
    local line = str.trim(lines[i])

    if line ~= '' then return compact.line(line, FleetMember.RESULT_WIDTH) end
  end
end

local function open_tool(found, history, dir)
  for i = #found.order, 1, -1 do
    local id = found.order[i]
    local state = found.tools[id]

    if not events.TOOL_FINISHED[state.status] then
      local name, argument = tool_label.label(state, id, dir)
      local label = argument and (name .. ' ' .. argument) or name

      return label, terminal_preview(history, id, state.terminal_updates)
    end
  end
end

local function state_of(session, found)
  if session.state == 'closed' then return STATE.gone end
  if session.waiting and #session:waiting() > 0 then return STATE.waiting end
  if session:running() then return STATE.working end
  if session.prompts and session.prompts:size() > 0 then return STATE.queued end
  if not found.prompt then return STATE.idle end

  local stop = found.stop and session.history[found.stop]
  local reason = stop and stop.reason

  if reason == 'cancelled' then return STATE.cancelled end
  if found.error or FAILED[reason] then return STATE.failed end
  if stop then return STATE.done end

  return STATE.idle
end

local function reply_of(session, found)
  local event = found.message and session.history[found.message]
  local text = event and event.text and str.trim(event.text) or ''

  return text ~= '' and text or nil
end

local function result_of(reply)
  if not reply then return nil end

  return compact.line((reply:gsub('[*`]+', ''):gsub('%s+', ' ')), FleetMember.RESULT_WIDTH)
end

local function error_of(session, found)
  local event = found.error and session.history[found.error]

  return event and event.message and tostring(event.message) or nil
end

local function usage_cost(session)
  local usage = session.usage and session:usage()

  return usage and usage.cost or nil
end

local function model_of(session)
  local choice = session.choice and session:choice('model')

  return choice and (choice.name or choice.value) or nil
end

function FleetMember.of(session)
  local history = session.history or {}
  local times = session.times or {}
  local found = scan(history)
  local state = state_of(session, found)
  local settled = FleetMember.SETTLED[state]
  local waiting = state == STATE.waiting and session:waiting()[1] or nil
  local reply = settled and reply_of(session, found) or nil

  local tool, preview

  if not settled then
    tool, preview = open_tool(found, history, session.dir)

    if not tool and state == STATE.working then preview = result_of(reply_of(session, found)) end
  end

  local member = {
    key = session.key,
    state = state,
    agent = session.agent and session.agent.name or nil,
    model = model_of(session),
    tool = tool,
    preview = preview,
    result = result_of(reply),
    reply = reply,
    error = state == STATE.failed and error_of(session, found) or nil,
    ask = waiting and (waiting.title or waiting.tool) or nil,
    cost = usage_cost(session),
    started = found.prompt and times[found.prompt] or nil,
    finished = settled and found.stop and times[found.stop] or nil,
  }

  member.digest = table.concat({
    member.state,
    tostring(member.tool),
    tostring(member.preview),
    tostring(member.result),
    tostring(member.error),
    tostring(member.ask),
    tostring(member.cost),
    tostring(member.model),
  }, '|')

  return FleetMember(member)
end

function FleetMember.starting(key)
  return FleetMember({ key = key, state = STATE.starting, digest = 'starting' })
end

function FleetMember.live(member)
  return member ~= nil and FleetMember.LIVE[member.state] == true
end

return FleetMember
