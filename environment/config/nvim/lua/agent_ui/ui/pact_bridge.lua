local pact = require('ui.pact')
local event = require('core.event')
local fs = require('core.system.fs')
local client = require('agent_ui.client')
local preview = require('ui.pact.preview')
local editor = require('core.editor.editor')

local pact_bridge = {}

pact_bridge.STATUS_MAP = {
  pending = 'pending',
  running = 'running',
  in_progress = 'running',
  completed = 'completed',
  done = 'completed',
  failed = 'failed',
  error = 'failed',
}

function pact_bridge.normalize_status(raw)
  return pact_bridge.STATUS_MAP[raw] or 'pending'
end

function pact_bridge.build_thread_snapshot(session)
  local tools = {}
  local by_id = {}
  local history = session and session.history or {}

  for _, event in ipairs(history) do
    if (event.kind == 'tool_call' or event.kind == 'tool_update') and event.id then
      local call = by_id[event.id]
      if not call then
        call = {
          id = tostring(event.id),
          title = tostring(event.title or event.id),
          status = pact_bridge.normalize_status(event.status),
          diffs = {},
        }
        by_id[event.id] = call
        tools[#tools + 1] = call
      end
      if event.title then call.title = tostring(event.title) end
      if event.status then call.status = pact_bridge.normalize_status(event.status) end
      if type(event.diffs) == 'table' then
        local diffs = {}
        for _, diff in ipairs(event.diffs) do
          if diff and diff.path then diffs[#diffs + 1] = { path = tostring(diff.path) } end
        end
        call.diffs = diffs
      end
    end
  end

  return {
    id = tostring(session and (session.key or session.id) or 'session'),
    tools = tools,
  }
end

function pact_bridge.create_session_port(session, contract, models, opts)
  opts = opts or {}
  local rev = 1
  local initial = pact_bridge.build_thread_snapshot(session)
  local handlers = opts.handlers
    or {
      inspect_diff = function(envelope)
        local path = envelope.args and envelope.args[2]
        if type(path) == 'string' and path ~= '' then editor.run('edit', { path }) end
      end,
    }

  local port = assert(pact.get_port())
  return port.create('AgentSession', contract, {
    models = models,
    initial = { thread = initial },
    handlers = handlers,
    on_intent = opts.on_intent,
    on_attach = function(channel)
      local events = client.events()
      local watched = { events.event, events.start, events.close }
      return client.on(watched, function(changed)
        if changed ~= session then return end
        rev = rev + 1
        channel:push('thread', pact_bridge.build_thread_snapshot(session), rev)
      end)
    end,
  })
end

function pact_bridge.register_services()
  local port = assert(pact.get_port())
  port.register_service('AgentSession', function(contract, models, opts)
    local session = opts and opts.session
    if not session and opts and opts.session_key then session = client.session(opts.session_key) end
    if not session then return nil, 'AgentSession service requires opts.session or opts.session_key' end

    return pact_bridge.create_session_port(session, contract, models, opts)
  end)

  return pact_bridge
end

function pact_bridge.unregister_services()
  local port = assert(pact.get_port())
  port.unregister_service('AgentSession')
  return pact_bridge
end

function pact_bridge.open_session(session_or_key, opts)
  opts = opts or {}
  local session = type(session_or_key) == 'table' and session_or_key or nil
  if not session and type(session_or_key) == 'string' then session = client.session(session_or_key) end
  if not session then
    local list = client.sessions()
    session = list and list[1] or nil
  end
  if not session then return nil, 'no active agent session found' end

  pact_bridge.register_services()
  local root = fs.dirname(fs.dirname(fs.dirname(fs.dirname(debug.getinfo(1, 'S').source:sub(2)))))
  local pact_path = opts.path or fs.joinpath(root, 'pact', 'agent_feed.pact')
  return preview.open(pact_path, {
    session = session,
    strict_ports = true,
    focus = opts.focus,
    host = opts.host,
    pane_name = 'agent-feed',
    on_intent = opts.on_intent,
  })
end

function pact_bridge.register_command()
  return event.command('PactSession', function(cmd_opts)
    local key = cmd_opts.args ~= '' and cmd_opts.args or nil
    local _, err = pact_bridge.open_session(key)
    if err then error(err, 0) end
  end, { nargs = '?', desc = 'Open live Pact SVG view for an agent session' })
end

return pact_bridge
