local rules = {}

rules.ROOTS = { 'lua/acp', 'lua/agent', 'lua/nvim_mcp', 'lua/surfaces', 'lua/sources', 'lua/ui' }

rules.RAW_BY_DESIGN = {
  ['lua/nvim_mcp/script.lua'] = 'wraps the raw API to track what a script creates',
  ['lua/nvim_mcp/server.lua'] = 'runs in the headless child Neovim as the RPC bridge',
  ['lua/nvim_mcp/run.lua'] = 'starts the bridge in the child Neovim',
  ['lua/core/editor/Extmark.lua'] = 'is the extmark wrapper, as it is in vgit',
  ['lua/ui/mount.lua'] = 'mounts and tears down real windows for specs',
}

rules.NEOVIM = {
  'api',
  'fn',
  'bo',
  'wo',
  'cmd',
  'uv',
  'loop',
  'keymap',
  'treesitter',
  'v',
  'o',
  'g',
  'b',
  'w',
  'schedule',
  'schedule_wrap',
  'defer_fn',
  'notify',
  'ui',
  'wait',
  'system',
  'filetype',
  'keycode',
}

rules.UTILITY = {
  NIL = true,
  deep_equal = true,
  deepcopy = true,
  empty_dict = true,
  inspect = true,
  json = true,
  base64 = true,
  list_extend = true,
  list_slice = true,
  pesc = true,
  split = true,
  startswith = true,
  tbl_contains = true,
  tbl_extend = true,
  tbl_filter = true,
  tbl_keys = true,
  tbl_map = true,
  trim = true,
}

rules.NEOVIM_SET = {}

for _, name in ipairs(rules.NEOVIM) do
  rules.NEOVIM_SET[name] = true
end

rules.ROOT_ALLOWED = {
  ['lua/nvim_mcp/outline.lua'] = { endswith = 2 },
  ['lua/ui/notifier/init.lua'] = { notify = 3 },
}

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

rules.NEOVIM_ALLOWED = {}

rules.LAYERS = {
  { 'agent_ui.types', 1 },
  { 'agent_ui.async', 1 },
  { 'agent_ui.settings', 1 },
  { 'agent_ui.vgit', 1 },
  { 'agent_ui.context', 2 },
  { 'agent_ui.agent', 2 },
  { 'agent_ui.servers', 2 },
  { 'agent_ui.permissions', 2 },
  { 'agent_ui.permission_rules', 2 },
  { 'agent_ui.session.Session', 3 },
  { 'agent_ui.session', 3 },
  { 'agent_ui.edits', 3 },
  { 'agent_ui.session.Workspace', 4 },
  { 'agent_ui.session.store', 4 },
  { 'agent_ui.session.hub', 5 },
  { 'agent_ui.session.SessionHub', 5 },
  { 'agent_ui.session.Admission', 5 },
  { 'agent_ui.tools', 6 },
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
  'agent_ui.agent',
  'agent_ui.follow',
  'agent_ui.permissions',
  'agent_ui.permission_rules',
  'agent_ui.edits',
  'agent_ui.servers',
  'agent_ui.tools',
}

rules.UPWARD_ALLOWED = {}

rules.DYNAMIC_ALLOWED = {
  ['agent_ui.cli.router'] = 1,
  ['agent_ui.servers'] = 2,
  ['agent_ui.settings'] = 1,
}

rules.REQUIRE_SCOPE_ALLOWED = {
  ['agent_ui.cli.router'] = 1,
  ['agent_ui.follow'] = 2,
  ['agent_ui.picker.SessionPicker'] = 1,
  ['agent_ui.picker.ThreadPanel'] = 1,
  ['agent_ui.picker.compose'] = 1,
  ['agent_ui.picker.rows'] = 1,
  ['agent_ui.session.fake_session'] = 1,
  ['agent_ui.transcript.view'] = 1,
  ['agent_ui.ui.actions'] = 1,
  ['agent_ui.ui.status'] = 3,
}

rules.PASCAL_EXEMPT = '%.calculators%.'

function rules.prefix(name, prefix)
  return name == prefix or name:sub(1, #prefix + 1) == prefix .. '.'
end

return rules
