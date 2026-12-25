local lazy = require('core.lazy')

local policy = require('acp.policy')
local object = lazy('core.utils.object')
local agent_tools = lazy('nvim_mcp.agent_tools')

local session_policy = {}

function session_policy._resolve_allow_exec(parent, requested)
  if not parent or requested ~= true then return false end

  return parent.depth == 0 or parent.allow_exec == true
end

function session_policy._resolve_ceiling(parent, restricted, allow_exec)
  local ceiling = parent and parent.ceiling or policy.DEFAULT_CEILING

  if restricted then ceiling = policy.clip(ceiling, policy.PRESETS.plan) end
  if parent and not allow_exec then ceiling = policy.clip(ceiling, policy.PRESETS.accept_edits) end

  return ceiling
end

function session_policy.build(agent, parent, opts)
  opts = opts or {}

  local restricted = opts.read_only == true or (parent ~= nil and parent.read_only == true)
  local allowed = agent_tools.select_tools(parent and parent.allowed_tools, opts.tools)

  if agent and agent.server == 'native' then
    restricted = restricted or (agent.meta and agent.meta.read_only == true)
    allowed = agent_tools.select_tools(agent.meta and agent.meta.tools, allowed)
  end

  local allow_exec = not restricted and session_policy._resolve_allow_exec(parent, opts.allow_exec)
  local ceiling = session_policy._resolve_ceiling(parent, restricted, allow_exec)
  if opts.ceiling then ceiling = policy.clip(ceiling, opts.ceiling) end

  local meta = {
    read_only = restricted or nil,
    ceiling = (restricted or (parent ~= nil and not allow_exec) or opts.ceiling ~= nil) and ceiling or nil,
    tools = allowed,
    thinking = opts.thinking,
    output_schema = opts.output_schema,
  }

  return {
    read_only = restricted == true,
    allow_exec = allow_exec,
    ceiling = ceiling,
    allowed_tools = allowed,
    meta = meta,
  }
end

function session_policy.snapshot(session)
  local mode = session:mode()
  local model = session:choice('model')

  return {
    model = model and model.value or nil,
    mode = mode and mode.id or nil,
    allow_exec = session.allow_exec == true,
    read_only = session.read_only == true,
    ceiling = session.ceiling and object.deep_copy(session.ceiling) or nil,
    allowed_tools = session.allowed_tools and object.deep_copy(session.allowed_tools) or nil,
    meta = session.meta and object.deep_copy(session.meta) or nil,
  }
end

return session_policy
