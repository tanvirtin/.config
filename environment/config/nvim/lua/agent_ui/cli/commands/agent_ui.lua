local lazy = require('core.lazy')

local agent_ui = lazy('agent_ui')
local str = lazy('core.utils.str')
local agent = lazy('agent_ui.agents')
local object = lazy('core.utils.object')
local notice = lazy('agent_ui.ui.notice')
local edits = lazy('agent_ui.transcript.view.edits')

local command = {}

local function scopes()
  local names = object.keys(edits.SCOPE)

  table.sort(names)

  return names
end

command.SUBCOMMANDS = {
  {
    name = 'ask',
    desc = 'Ask the agent, from the lines of a range',
    arguments = {},
    run = function(rest, args)
      if rest == '' then return notice.warn('ask what? :Agent ask <prompt>') end

      return agent_ui.ask(rest, { range = args.range > 0 and { args.line1, args.line2 } or nil })
    end,
  },
  {
    name = 'new',
    desc = 'Open a new session, with an agent if you name one',
    arguments = function()
      return agent.get_names()
    end,
    run = function(rest)
      return agent_ui.new({ agent = rest ~= '' and rest or nil })
    end,
  },
  {
    name = 'switch',
    desc = 'The session selector: new, open, delete',
    arguments = {},
    run = function()
      return agent_ui.switch()
    end,
  },
  {
    name = 'cancel',
    desc = 'Stop the running turn',
    arguments = {},
    run = function()
      return agent_ui.cancel()
    end,
  },
  {
    name = 'fork',
    desc = 'Fork the session from the reply under the cursor',
    arguments = {},
    run = function()
      return agent_ui.fork()
    end,
  },
  {
    name = 'changes',
    desc = 'Every file the session changed, in vgit',
    arguments = {},
    run = function()
      return agent_ui.changes()
    end,
  },
  {
    name = 'revert',
    desc = 'Revert an edit, a turn or the session after a vgit preview',
    arguments = scopes,
    run = function(rest)
      return agent_ui.revert(rest)
    end,
  },
  {
    name = 'quickfix',
    desc = 'Send an edit, a turn or the session to the quickfix list',
    arguments = scopes,
    run = function(rest)
      return agent_ui.quickfix(rest)
    end,
  },
  {
    name = 'compose',
    desc = 'Open the composer for the current session, over the cursor line in a code window',
    arguments = {},
    run = function()
      return agent_ui.compose()
    end,
  },
  {
    name = 'waiting',
    desc = 'Go to the request waiting for you',
    arguments = {},
    run = function()
      return agent_ui.waiting()
    end,
  },
  {
    name = 'permissions',
    desc = 'The session\'s grants, saved rules and decisions',
    arguments = {},
    run = function()
      return agent_ui.permissions()
    end,
  },
}

function command.find(name)
  for _, sub in ipairs(command.SUBCOMMANDS) do
    if sub.name == name then return sub end
  end
end

function command.names()
  return object.map(function(sub)
    return sub.name
  end, command.SUBCOMMANDS)
end

function command.complete(lead, line)
  local words = str.split(str.trim(line:gsub('^%S+', '')), '%s+', { trimempty = true })
  local typing_first = #words == 0 or (#words == 1 and not line:match('%s$'))

  if typing_first then
    return object.filter(function(name)
      return str.starts_with(name, lead)
    end, command.names())
  end

  local sub = command.find(words[1])
  local options = sub and (type(sub.arguments) == 'function' and sub.arguments() or sub.arguments) or {}

  return object.filter(function(name)
    return str.starts_with(name, lead)
  end, options)
end

function command.execute(args)
  local text = str.trim(args.args or '')
  local name, rest = text:match('^(%S+)%s*(.*)$')

  if not name then return agent_ui.switch() end

  local sub = command.find(name)

  if not sub then
    return notice.warn(string.format('no Agent command "%s"; try %s', name, table.concat(command.names(), ', ')))
  end

  return sub.run(rest, args)
end

return {
  name = 'Agent',
  opts = {
    nargs = '*',
    range = true,
    complete = command.complete,
    desc = 'Drive Agent: ask, compose, new, switch, cancel, fork, changes, revert, quickfix, waiting, permissions',
  },
  execute = command.execute,
  command = command,
}
