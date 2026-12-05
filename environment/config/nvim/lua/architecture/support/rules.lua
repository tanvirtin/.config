-- The policy the architecture suite enforces. Kept in one place so the specs read
-- as rules, and so tightening a rule never means hunting through several files.

local rules = {}

rules.ROOTS = { 'lua/acp', 'lua/nvim_mcp', 'lua/surfaces', 'lua/sources', 'lua/ui' }

-- Files whose whole job is to touch the raw Neovim API, so they are exempt from
-- the "reach Neovim through core" rule.
rules.RAW_BY_DESIGN = {
  ['lua/nvim_mcp/script.lua'] = 'wraps the raw API to track what a script creates',
  ['lua/nvim_mcp/server.lua'] = 'runs in the headless child Neovim as the RPC bridge',
  ['lua/nvim_mcp/run.lua'] = 'starts the bridge in the child Neovim',
  ['lua/ui/Extmark.lua'] = 'is the extmark wrapper, as it is in vgit',
  ['lua/ui/mount.lua'] = 'mounts and tears down real windows for specs',
}

-- Neovim helpers harness code may name, once cored. The count per module only
-- shrinks: each removal is locked in by the tight-allowlist rule.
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

-- Raw reaches in the shared roots that predate the AST rule, keyed by module
-- path and helper name. Shrink-only: the second roots rule fails when a budget is
-- no longer used, so each cleanup must remove its entry in the same change.
rules.ROOT_ALLOWED = {
  ['lua/acp/terminal/wire.lua'] = { base64 = 1 },
  ['lua/nvim_mcp/outline.lua'] = { endswith = 2 },
  ['lua/ui/notifier/init.lua'] = { notify = 3 },
}

-- Files that exist to register themselves on require, with no export to return.
-- Everything else returns once, as its last statement.
rules.NO_EXPORT = {
  ['harness.transcript.model.content.json'] = 'binds a hit test on load',
  ['harness.transcript.model.content.markdown'] = 'binds a hit test on load',
}

-- module name -> the number of raw vim.* accesses it is still allowed. Empty:
-- harness reaches Neovim only through core and ui, with no exceptions left.
rules.NEOVIM_ALLOWED = {}

-- The layers of harness, deepest last. A module may require its own layer or
-- lower-numbered ones, never higher.
rules.LAYERS = {
  { 'harness.types', 1 },
  { 'harness.async', 1 },
  { 'harness.settings', 1 },
  { 'harness.vgit', 1 },
  { 'harness.context', 2 },
  { 'harness.agent', 2 },
  { 'harness.servers', 2 },
  { 'harness.permissions', 2 },
  { 'harness.permission_rules', 2 },
  { 'harness.session.Session', 3 },
  { 'harness.session', 3 },
  { 'harness.edits', 3 },
  { 'harness.session.Workspace', 4 },
  { 'harness.session.store', 4 },
  { 'harness.session.hub', 5 },
  { 'harness.session.SessionHub', 5 },
  { 'harness.session.Admission', 5 },
  { 'harness.tools', 6 },
  { 'harness.follow', 6 },
  { 'harness.client', 6 },
  { 'harness.features', 6 },
  { 'harness.transcript', 6 },
  { 'harness.transcript.view', 7 },
  { 'harness.transcript.effects', 7 },
  { 'harness.ui', 7 },
  { 'harness.composer', 7 },
  { 'harness.asks', 7 },
  { 'harness.picker', 7 },
  { 'harness.presence', 7 },
  { 'harness.scene', 7 },
  { 'harness.sim', 8 },
  { 'harness.cli', 8 },
  { 'harness', 8 },
}

-- Each entry is a field name that belongs to the wire protocol, or a string
-- prefix that only exists in wire payloads. Matching is AST based: comments do
-- not count, and neither does prose inside a string unless it is a protocol
-- string.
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

-- The UI may see the session domain only through the client facade.
rules.UI = { 'harness.transcript', 'harness.composer', 'harness.asks', 'harness.picker', 'harness.ui' }

rules.DOMAIN = {
  'harness.session',
  'harness.agent',
  'harness.follow',
  'harness.permissions',
  'harness.permission_rules',
  'harness.edits',
  'harness.servers',
  'harness.tools',
}

-- Upward edges that are still tolerated. The tight-allowlist rule makes each one
-- disappear on its own the day the require is removed.
rules.UPWARD_ALLOWED = {}

-- module name -> the number of non-literal require/lazy calls it may make. New
-- dynamic edges need a deliberate entry here, and a removal must remove the
-- entry in the same change.
rules.DYNAMIC_ALLOWED = {
  ['harness.cli.router'] = 1,
  ['harness.servers'] = 2,
  ['harness.settings'] = 1,
}

-- module name -> the number of literal require/lazy calls still made inside a
-- function body. These are deferred edges that belong at module scope, bound
-- with `lazy(...)` once. The budget only shrinks.
rules.REQUIRE_SCOPE_ALLOWED = {
  ['harness.cli.router'] = 1,
  ['harness.follow'] = 2,
  ['harness.picker.SessionPicker'] = 1,
  ['harness.picker.ThreadPanel'] = 1,
  ['harness.picker.compose'] = 1,
  ['harness.picker.rows'] = 1,
  ['harness.session.fake_session'] = 1,
  ['harness.transcript.view'] = 1,
  ['harness.ui.actions'] = 1,
  ['harness.ui.status'] = 3,
}

-- Files matching this are allowed to name a class without defining one: the
-- calculators are plain functions that the PascalCase naming rule does not fit.
rules.PASCAL_EXEMPT = '%.calculators%.'

function rules.prefix(name, prefix)
  return name == prefix or name:sub(1, #prefix + 1) == prefix .. '.'
end

return rules
