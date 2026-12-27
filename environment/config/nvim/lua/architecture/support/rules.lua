local budgets = require('architecture.support.budgets')

local rules = {}

rules.BUDGETS = budgets

rules.FUNCTION_ACTIONS = {}

for action in
  ([[
abort accept acknowledge activate add address adjust adopt advance aggregate align allocate allow animate
annotate announce answer append apply approve archive ask assert assign attach await backfill batch begin bind blend
boot broadcast build cache calculate call can cancel capture catch change check clean clear clip clone
close coerce collect combine compare compile complete compose compress conclude configure connect
consolidate consume continue convert copy correct count create crop cut debounce declare decode decorate
dedupe defer define delete deliver deny describe deserialize destroy detach detect diff disable discard
disconnect dismiss dispatch display dispose drain draw drive drop dump edit emit enable encode enqueue
ensure enter enumerate escape estimate evaluate execute exit expand expect export extend extract fail
fetch fill filter finalize find finish fit flatten flush focus fold follow forget fork format forward
freeze gather generate get guard guess handle has hash hide highlight hydrate ignore import infer
initialize insert inspect install interrupt invert invoke is join jump keep kill land launch list listen load
log lower make mark measure merge mount move normalize notify observe omit open pack pad paint parse
patch pause peek persist pick pin place play populate post prefer prepare prepend press print process
prune publish pull push put queue quote raise read reap rebuild receive reconcile redecorate redirect redraw reduce
refresh register reject release reload remember remove rename render reorder repair repeat replace replay reply report
request require reserve reset resize resolve restore resume retry return reveal reverse rewrite route run save
scan schedule scroll search seek select send serialize set settle setup should show signal skip sleep
slice snapshot sort spawn split start steer step stop store stream strip submit subscribe substitute suspend
swap sync take teardown throw tick toggle touch trace track trim truncate try unbind uncover undo unfold
unhide unload unmount unpack unpin unregister unsubscribe update upload use using validate verify visit wait
wake walk warn watch with wrap write yank
]]):gmatch('%S+')
do
  rules.FUNCTION_ACTIONS[action] = true
end

rules.CONVENTIONAL_FUNCTION_NAMES = {
  constructor = true,
  new = true,
  __add = true,
  __call = true,
  __concat = true,
  __div = true,
  __eq = true,
  __gc = true,
  __index = true,
  __ipairs = true,
  __le = true,
  __len = true,
  __lt = true,
  __mod = true,
  __mul = true,
  __newindex = true,
  __pairs = true,
  __pow = true,
  __sub = true,
  __tostring = true,
  __unm = true,
}

rules.ACTION_PREFIXES = {
  '^_*on_',
  '^_*with_',
  '^_*using_',
  '^_*is_',
  '^_*has_',
  '^_*can_',
  '^_*should_',
  '^_*to_',
  '^_*from_',
}

function rules.is_action_name(name)
  if rules.CONVENTIONAL_FUNCTION_NAMES[name] then return true end

  for _, pattern in ipairs(rules.ACTION_PREFIXES) do
    if name:match(pattern) ~= nil then return true end
  end

  local word = name:match('^_*([%u]?%l+)')
  return word ~= nil and rules.FUNCTION_ACTIONS[word:lower()] == true
end

rules.CLASS_HELPERS = {}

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

rules.NO_EXPORT = {
  ['agent_ui.transcript.model.content.json'] = 'binds a hit test on load',
  ['agent_ui.transcript.model.content.markdown'] = 'binds a hit test on load',
}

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

rules.WIRE_FIELDS = { _meta = true }

rules.PASCAL_EXEMPT = '%.calculators%.'

function rules.has_prefix(name, prefix)
  return name == prefix or name:sub(1, #prefix + 1) == prefix .. '.'
end

rules.prefix = rules.has_prefix

return rules
