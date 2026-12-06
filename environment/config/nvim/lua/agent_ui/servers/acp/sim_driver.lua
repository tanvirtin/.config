local async = require('agent_ui.async')
local jsonrpc = require('agent_ui.servers.acp.jsonrpc')
local Connection = require('agent_ui.servers.acp.Connection')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

local SimDriver = {}

SimDriver.__index = SimDriver

SimDriver.NAME = 'acp'

function SimDriver.new()
  local driver = setmetatable({ id = 's1', ids = {}, asked = 0 }, SimDriver)

  driver.agent = fake_agent.new({
    ['session/prompt'] = function(message)
      driver.held = message
      return {}
    end,
  })
  driver.connection = Connection(driver.agent)

  return driver
end

function SimDriver:say(text)
  self.agent:push(fake_agent.chunk(self.id, text))
  async.drain()
end

function SimDriver:think(text)
  self.agent:push(fake_agent.update(self.id, {
    sessionUpdate = 'agent_thought_chunk',
    content = { type = 'text', text = text },
  }))
  async.drain()
end

function SimDriver:ask(tool)
  self.asked = self.asked + 1
  self.ids[self.asked] = 'perm-' .. self.asked
  self.agent:push(fake_agent.permission(self.id, tool, self.ids[self.asked]))
  async.drain()
end

function SimDriver:tool(id, title, kind)
  self.agent:push(
    fake_agent.update(
      self.id,
      { sessionUpdate = 'tool_call', toolCallId = id, title = title, kind = kind or 'read', status = 'pending' }
    )
  )
  async.drain()
end

function SimDriver:tool_done(id, output, status)
  self.agent:push(fake_agent.update(self.id, {
    sessionUpdate = 'tool_call_update',
    toolCallId = id,
    status = status or 'completed',
    content = { { type = 'content', content = { type = 'text', text = output or 'ok' } } },
  }))
  async.drain()
end

function SimDriver:elicit()
  self.agent:push(fake_agent.elicitation(self.id))
  async.drain()
end

function SimDriver:replies(index)
  local count = 0

  for _, message in ipairs(self.agent.sent) do
    if message.id == self.ids[index] and message.method == nil then count = count + 1 end
  end

  return count
end

function SimDriver:finish()
  local held = self.held

  if not held then return end

  self.held = nil
  self.agent:push(jsonrpc.result(held.id, { stopReason = 'end_turn' }))
  async.drain()
end

function SimDriver:crash()
  self.held = nil
  self.agent:exit(1)
  async.drain()
end

return SimDriver
