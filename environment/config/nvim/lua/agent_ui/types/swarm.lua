local str = require('core.utils.str')

local swarm = {}

swarm.COMMAND = {
  name = 'swarm',
  hint = '[goal]',
  description = 'lead a swarm of sessions on a goal, or on this conversation',
}

swarm.CONVERSATION = 'The task we have been working on in this conversation.'

swarm.BRIEF = table.concat({
  'You lead a swarm of agent sessions on this goal:',
  '',
  '%s',
  '',
  'Split it into parts that other agents can do side by side, and start a session for each part with',
  'session_new, on the cheapest model that can do it. Give each one a task it can finish on its own:',
  'what to change, where, and how to know it is done. Keep the parts that need the whole picture for yourself.',
  '',
  'Coordinate with session_message. Members mail you when they finish, get stuck or find something the',
  'others need; answer them and pass on what matters. Wait with session_wait rather than reading in a loop.',
  '',
  'When the goal is met, check the members\' work, close the sessions you started, and report here what',
  'was done, by whom, and anything left open. If the goal is small enough to do alone, just do it.',
}, '\n')

function swarm.brief(goal)
  goal = str.trim(goal or '')

  return string.format(swarm.BRIEF, goal ~= '' and goal or swarm.CONVERSATION)
end

function swarm.parse(text)
  if type(text) ~= 'string' then return nil end

  local head, tail = swarm.BRIEF:match('^(.-)%%s(.*)$')

  text = str.trim(text)

  if #text < #head + #tail or text:sub(1, #head) ~= head or text:sub(-#tail) ~= tail then return nil end

  local goal = str.trim(text:sub(#head + 1, #text - #tail))

  return goal == swarm.CONVERSATION and '' or goal
end

function swarm.expand(text)
  local goal = str.trim(text or ''):match('^/' .. swarm.COMMAND.name .. '(%s.*)$')

  if not goal and str.trim(text or '') ~= '/' .. swarm.COMMAND.name then return nil end

  return swarm.brief(goal)
end

return swarm
