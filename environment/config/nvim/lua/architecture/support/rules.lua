local rules = {}

rules.ROOTS = { 'lua/acp', 'lua/agent', 'lua/nvim_mcp', 'lua/surfaces', 'lua/sources', 'lua/ui' }

rules.NAMESPACE_LAYERS = {
  compact = 0,
  core = 1,
  acp = 1,
  agent = 2,
  ui = 2,
  sources = 2,
  surfaces = 3,
  nvim_mcp = 4,
  features = 5,
}

rules.NAMESPACE_ROOTS = {
  'lua/core',
  'lua/acp',
  'lua/agent',
  'lua/ui',
  'lua/sources',
  'lua/surfaces',
  'lua/nvim_mcp',
  'lua/features',
}

rules.NAMESPACE_OUTSIDE = { 'config', 'plugins', 'agent_ui' }

rules.LAYERS = {
  { 'agent_ui.types', 1 },
  { 'agent_ui.async', 1 },
  { 'agent_ui.settings', 1 },
  { 'agent_ui.vgit', 1 },
  { 'agent_ui.context', 2 },
  { 'agent_ui.agents', 2 },
  { 'agent_ui.servers', 2 },
  { 'agent_ui.permissions', 2 },
  { 'agent_ui.session.Session', 3 },
  { 'agent_ui.session.history', 3 },
  { 'agent_ui.session.gates', 3 },
  { 'agent_ui.session.queue', 3 },
  { 'agent_ui.session', 3 },
  { 'agent_ui.edits', 3 },
  { 'agent_ui.session.Workspace', 4 },
  { 'agent_ui.session.store', 4 },
  { 'agent_ui.session.hub', 5 },
  { 'agent_ui.session.SessionHub', 5 },
  { 'agent_ui.session.gates.Admission', 5 },
  { 'agent_ui.fleet', 6 },
  { 'agent_ui.follow', 6 },
  { 'agent_ui.client', 6 },
  { 'agent_ui.features', 6 },
  { 'agent_ui.transcript', 6 },
  { 'agent_ui.transcript.view', 7 },
  { 'agent_ui.transcript.effects', 7 },
  { 'agent_ui.ui', 7 },
  { 'agent_ui.composer', 7 },
  { 'agent_ui.asks', 7 },
  { 'agent_ui.picker', 7 },
  { 'agent_ui.presence', 7 },
  { 'agent_ui.scene', 7 },
  { 'agent_ui.sim', 8 },
  { 'agent_ui.cli', 8 },
  { 'agent_ui.health', 8 },
  { 'agent_ui', 8 },
}

rules.WIRE = {
  { identifier = 'sessionUpdate' },
  { identifier = 'toolCallId' },
  { identifier = 'rawInput' },
  { identifier = 'optionId' },
  { identifier = '_meta' },
  { identifier = 'jsonrpc' },
  { identifier = 'stopReason' },
  { identifier = 'configOptions' },
  { identifier = 'sessionId' },
  { identifier = 'agentCapabilities' },
  { identifier = 'promptCapabilities' },
  { string = 'session/' },
}

rules.UI = { 'agent_ui.transcript', 'agent_ui.composer', 'agent_ui.asks', 'agent_ui.picker', 'agent_ui.ui' }

rules.DOMAIN = {
  'agent_ui.session',
  'agent_ui.agents',
  'agent_ui.follow',
  'agent_ui.permissions',
  'agent_ui.edits',
  'agent_ui.servers',
  'agent_ui.fleet',
}

rules.BOUNDARIES = {
  {
    name = 'reaches a server only through agent_ui.servers',
    from = { 'agent_ui' },
    except = { 'agent_ui.servers' },
    forbid_submodules = { 'agent_ui.servers' },
  },
  {
    name = 'talks to vgit only through agent_ui.vgit',
    from = { 'agent_ui' },
    except = { 'agent_ui.vgit' },
    forbid = { 'vgit' },
  },
  {
    name = 'lets the UI reach the session domain only through agent_ui.client',
    from = rules.UI,
    forbid = rules.DOMAIN,
  },
  {
    name = 'keeps agent_ui.agents independent of agent_ui.permissions',
    from = { 'agent_ui.agents' },
    forbid = { 'agent_ui.permissions' },
  },
  {
    name = 'keeps session subpackages decoupled from hub and workspace orchestration',
    from = { 'agent_ui.session.history', 'agent_ui.session.queue', 'agent_ui.session.gates' },
    except = { 'agent_ui.session.gates.Admission' },
    forbid = {
      'agent_ui.session.Workspace',
      'agent_ui.session.store',
      'agent_ui.session.hub',
      'agent_ui.session.SessionHub',
    },
  },
}

rules.UPWARD_ALLOWED = {}

rules.DYNAMIC_ALLOWED = {
  ['agent_ui.cli.router'] = 1,
  ['agent_ui.servers'] = 2,
  ['agent_ui.settings'] = 1,
  ['core.lazy'] = 4,
  ['nvim_mcp.tools'] = 1,
  ['sources'] = 1,
}

rules.REQUIRE_SCOPE_ALLOWED = {}

function rules.has_prefix(name, prefix)
  return name == prefix or name:sub(1, #prefix + 1) == prefix .. '.'
end

rules.prefix = rules.has_prefix

return rules
