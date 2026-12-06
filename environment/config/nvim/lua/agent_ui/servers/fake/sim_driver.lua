local async = require('agent_ui.async')
local events = require('agent_ui.types.events')
local fake_server = require('agent_ui.servers.fake')

local SimDriver = {}

SimDriver.__index = SimDriver

SimDriver.NAME = 'typed'

function SimDriver.new()
  local driver = setmetatable({ asked = 0, answers = {} }, SimDriver)

  driver.connection = fake_server.connect(nil, '/w')
  driver.id = driver.connection:new_session().id

  function driver.connection.prompt(connection, _, prompt)
    connection.prompts[#connection.prompts + 1] = prompt
    driver.held = async.Future.new()

    local reason = async.await(driver.held)

    driver.held = nil

    if driver.crashed then return nil, 'agent closed' end

    return reason
  end

  return driver
end

function SimDriver:say(text)
  self.connection:_deliver(self.id, events.new({ kind = events.KIND.message, text = text }))
  async.drain()
end

function SimDriver:ask(tool)
  self.asked = self.asked + 1
  self.answers[self.asked] =
    self.connection.delegates[self.id].permission({ tool = tool, id = 'perm-' .. self.asked, title = tool })
  async.drain()
end

function SimDriver:replies(index)
  return self.answers[index].done and 1 or 0
end

function SimDriver:finish()
  if not self.held then return end

  self.held:set_result(events.STOP_REASON.end_turn)
  async.drain()
end

function SimDriver:crash()
  local held = self.held

  self.crashed = true
  self.connection.delegates[self.id].close('crash')

  if held then held:set_result(nil) end

  async.drain()
end

return SimDriver
