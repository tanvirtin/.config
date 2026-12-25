local lazy = require('core.lazy')

local guides = lazy('ui.guides')
local schema = lazy('core.schema')
local tools = lazy('nvim_mcp.tools')
local list = lazy('core.utils.list')
local hub = lazy('agent_ui.session.hub')
local store = lazy('agent_ui.session.store')
local tool_util = lazy('nvim_mcp.tools.util')
local orchestrator = require('agent_ui.fleet.orchestrator')

local fleet_tools = {}

fleet_tools.WAIT = orchestrator.WAIT
fleet_tools.TURN_BREAK = orchestrator.TURN_BREAK
fleet_tools.on_show = orchestrator.on_show
fleet_tools.get_agents = orchestrator.get_agents
fleet_tools.start_map = orchestrator.start_map
fleet_tools.start_worker = orchestrator.start_worker
fleet_tools.close_settled = orchestrator.close_settled
fleet_tools.wait_for = orchestrator.wait_for
fleet_tools.validate_depth = orchestrator.validate_depth
fleet_tools.check_endpoint = orchestrator.check_endpoint

local KEY = { name = 'session', type = schema.str({ description = 'Session key, such as h3.' }) }

local WORKER_PARAMS = {
  { name = 'read_only', type = schema.bool(), optional = true },
  { name = 'tools', type = schema.list(schema.str()), optional = true },
  { name = 'thinking', type = schema.bool(), optional = true },
  { name = 'output_schema', type = schema.dict(schema.any()), optional = true },
  { name = 'wait', type = schema.bool(), optional = true },
  { name = 'timeout_ms', type = schema.int(), optional = true },
  {
    name = 'agent',
    type = schema.str({
      description = 'Agent name. Child sessions default to the native agent. Set an agent explicitly when the task needs another worker.',
    }),
    optional = true,
  },
  {
    name = 'model',
    type = schema.str({
      description = 'Model to run it on, as the agent names it (such as haiku). Pick the cheapest model that can do the work.',
    }),
    optional = true,
  },
  {
    name = 'allow_exec',
    type = schema.bool({
      description = 'Let the child run lua, ex and ui_keys in the editor without asking the user. Grant it only when its task needs code run in the editor. A child cannot grant more than it was given.',
    }),
    optional = true,
  },
}

fleet_tools.TOOLS = {
  {
    name = 'agent_list',
    risk = 'read',
    summary = 'List configured agents, local endpoints, models and delegation capabilities. Set probe to check local availability and discover models.',
    params = { { name = 'probe', type = schema.bool(), optional = true } },
    fn = orchestrator.get_agents,
  },
  {
    name = 'session_list',
    risk = 'read',
    summary = 'Agent sessions running in this directory: key, agent, title, state, parent and nesting depth. "you" marks your own session.',
    params = {},
    fn = orchestrator.get_sessions,
  },
  {
    name = 'session_new',
    risk = 'write',
    handoffs = { session_wait = true },
    summary = 'Start a child and return its key, or pass a prompt with wait=true to return session_wait results. Native workers support read_only, a narrower tools list, thinking and output_schema for validated data.',
    params = list.concat({
      { name = 'prompt', type = schema.str(), optional = true },
      { name = 'show', type = schema.bool(), optional = true },
    }, WORKER_PARAMS),
    fn = orchestrator.start_session,
  },
  {
    name = 'session_map',
    risk = 'write',
    handoffs = { session_wait = true },
    summary = 'Run one native worker per item (1 to 64). Each {item} in the prompt is replaced literally, or the target is appended. Defaults to read-only, thinking off, waiting and closing settled workers. Use wait=false for keys, or close=false to keep workers.',
    params = list.concat({
      { name = 'items', type = schema.list(schema.str()) },
      { name = 'prompt', type = schema.str() },
      {
        name = 'close',
        type = schema.bool({
          description = 'Close settled workers after collecting results when waiting. Defaults to true.',
        }),
        optional = true,
      },
    }, WORKER_PARAMS),
    fn = orchestrator.start_map,
  },
  {
    name = 'session_prompt',
    risk = 'write',
    summary = 'Send a follow-up prompt to an idle session in this directory. Returns at once; follow it with session_read.',
    params = { KEY, { name = 'text', type = schema.str() } },
    fn = orchestrator.send_prompt,
  },
  {
    name = 'session_message',
    risk = 'write',
    summary = 'Message another session in this directory, busy or idle, to work as a swarm: split a task, hand off work, share what you found, ask or answer. A busy session gets it mid-turn, at its next step; an idle one starts a turn on it. It arrives as <mail from="your key">, and replies come back to you the same way.',
    params = { KEY, { name = 'text', type = schema.str() } },
    fn = orchestrator.send_message,
  },
  {
    name = 'session_read',
    risk = 'read',
    summary = 'A session\'s state and its transcript as text. Pass the returned "next" as since to read only what is new.',
    params = { KEY, { name = 'since', type = schema.int(), optional = true } },
    fn = orchestrator.read_session,
  },
  {
    name = 'session_summary',
    risk = 'read',
    summary = 'A compact read-only summary of a session: model, state, elapsed time, cost, turns, tools, changed files, waiting ask, queued prompts, parent and children, last reply and error. Use it before reading a whole transcript.',
    params = { KEY },
    fn = orchestrator.get_summary,
  },
  {
    name = 'session_diff',
    risk = 'read',
    summary = 'The net unified diff of the edits a session reported, one per changed file, with 3 context lines. Only reported edits are included, not changes made by shell commands or without a diff.',
    params = {
      KEY,
      {
        name = 'path',
        type = schema.str({ description = 'Only this file, absolute or relative to the session directory.' }),
        optional = true,
      },
    },
    fn = orchestrator.diff_session,
  },
  {
    name = 'session_wait',
    risk = 'write',
    summary = 'Wait for sessions and collect their state, item, result, structured data, error, model and cost. Pending keys appear under running, including those waiting for user input. Set close=true to close settled workers. timeout_ms defaults to 120000 and is capped at 600000.',
    params = {
      { name = 'sessions', type = schema.list(schema.str({ description = 'Session keys, such as h3.' })) },
      {
        name = 'close',
        type = schema.bool({
          description = 'Close settled sessions after reading results. Active sessions and parents with remaining children stay open.',
        }),
        optional = true,
      },
      { name = 'until_any', type = schema.bool(), optional = true },
      { name = 'timeout_ms', type = schema.int(), optional = true },
    },
    fn = orchestrator.wait_sessions,
  },
  {
    name = 'session_cancel',
    risk = 'write',
    summary = 'Stop the running turn of a session in this directory.',
    params = { KEY },
    fn = orchestrator.cancel_session,
  },
  {
    name = 'session_close',
    risk = 'write',
    summary = 'End a session in this directory. Its transcript stays open for the user.',
    params = { KEY },
    fn = orchestrator.close_session,
  },
}

function fleet_tools.register(anchor)
  tools.register('session', fleet_tools.TOOLS)
  tool_util.set_anchor(anchor)
  if fleet_tools._unsubscribe then fleet_tools._unsubscribe() end

  fleet_tools._unsubscribe = store.on({ 'event', 'close' }, function(session, update)
    if update == nil or update.kind == 'prompt' then guides.clear(session.key) end
  end)
  tools.observe_edits('session', function(caller, diff)
    local session = caller and hub.session(caller)

    if session then session:record_edit(diff) end
  end)
  tools.attach_notes('steer', function(caller)
    local session = caller and hub.session(caller)

    return session and session:running() and session:steering():take() or nil
  end)
end

return fleet_tools
