local async = require('agent_ui.async')
local servers = require('agent_ui.servers')
local object = require('core.utils.object')
local events = require('agent_ui.types.events')
local Session = require('agent_ui.session.Session')
local VirtualClock = require('core.testing.VirtualClock')

local runner = {}

local K = events.KIND

local SHOWN = { [K.prompt] = true, [K.message] = true, [K.permission] = true, [K.stop] = true, [K.error] = true }

local function count(history, kind)
  local n = 0

  for _, event in ipairs(history) do
    if event.kind == kind then n = n + 1 end
  end

  return n
end

local function unanswered(run)
  local n = 0

  for _, ask in ipairs(run.asks) do
    if not ask.future.done then n = n + 1 end
  end

  return n
end

function runner.projection(session)
  local out = {}

  for _, event in ipairs(session.history) do
    if SHOWN[event.kind] then out[#out + 1] = event.kind end
  end

  return out
end

local function check(run)
  local session, driver = run.session, run.driver

  for _, move in ipairs(run.transitions) do
    if not (Session.TRANSITIONS[move.from] or {})[move.to] then
      return string.format('illegal transition %s -> %s', move.from, move.to)
    end
  end

  for i, ask in ipairs(run.asks) do
    local replies = driver:replies(i)
    local expected = ask.future.done and 1 or 0

    if replies ~= expected then
      return string.format('permission %d (%s) answered %d times, expected %d', i, ask.tool, replies, expected)
    end
  end

  local pending = 0

  for _ in pairs(session.permissions.pending) do
    pending = pending + 1
  end

  if session.state ~= Session.STATE.closed and pending ~= unanswered(run) then
    return string.format('%d permissions pending in the gate, %d unanswered by the agent', pending, unanswered(run))
  end

  local answered = #run.asks - unanswered(run)
  local recorded = count(session.history, K.permission)

  if recorded ~= answered then
    return string.format('%d permission events recorded, %d answered', recorded, answered)
  end

  local stops = count(session.history, K.stop)

  if stops > run.prompts then return string.format('%d stops for %d prompts', stops, run.prompts) end

  if session.state == Session.STATE.running and driver.held == nil then return 'running with no turn in flight' end
  if session.state == Session.STATE.idle and driver.held ~= nil then return 'idle with a turn still in flight' end
end

local STEPS = {
  send = function(run, step)
    run.prompts = run.prompts + 1
    run.session:prompt(step[2])
    async.drain()
  end,
  say = function(run, step)
    run.driver:say(step[2])
  end,
  ask = function(run, step)
    run.driver:ask(step[2])
  end,
  answer = function(run, step)
    run.asks[step[2]].future:set_result(step[3] or 'allow_once')
    async.drain()
  end,
  finish = function(run)
    run.driver:finish()
  end,
  advance = function(run, step)
    run.time:advance(step[2])
  end,
  crash = function(run)
    run.driver:crash()
  end,
  expect = function(run, step)
    local what, want = step[2], step[3]
    local got

    if what == 'state' then
      got = run.session.state
    elseif what == 'pending' then
      got = unanswered(run)
    elseif what == 'stops' then
      got = count(run.session.history, K.stop)
    else
      error('unknown expectation ' .. tostring(what))
    end

    if got ~= want then
      error(string.format('expected %s = %s, got %s', what, object.inspect(want), object.inspect(got)))
    end
  end,
}

local function start(Driver)
  local run = { asks = {}, transitions = {}, prompts = 0, time = VirtualClock.install(), driver = Driver.new() }

  run.session = Session({
    key = 'sim',
    id = run.driver.id,
    dir = '/w',
    connection = run.driver.connection,
    approve = function(request)
      local ask = { tool = request.tool, future = async.Future.new() }

      run.asks[#run.asks + 1] = ask

      return ask.future
    end,
  }):attach()

  local to = run.session.transition

  run.session.transition = function(session, state)
    run.transitions[#run.transitions + 1] = { from = session.state, to = state }

    return to(session, state)
  end

  return run
end

function runner.run(Driver, steps)
  local run = start(Driver)
  local result = { driver = Driver.NAME, steps = #steps }

  for i, step in ipairs(steps) do
    local ok, err = pcall(STEPS[step[1]], run, step)
    local broken = not ok and tostring(err) or check(run)

    run.transitions = {}

    if broken then
      result.failure = { step = i, reason = broken }
      break
    end
  end

  result.projection = runner.projection(run.session)
  result.elapsed = run.time.time - VirtualClock.START
  run.time:uninstall()

  return result
end

function runner.all(steps)
  local out = {}

  for _, Driver in ipairs(servers.simulators()) do
    out[#out + 1] = runner.run(Driver, steps)
  end

  return out
end

return runner
