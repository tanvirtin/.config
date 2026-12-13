local rules = {}

function rules._load_allowlist(module_name)
  local counts = {}

  for path, names in pairs(require(module_name)) do
    for name in names:gmatch('%S+') do
      local key = path .. ':' .. name
      counts[key] = (counts[key] or 0) + 1
    end
  end

  return counts
end

rules.FUNCTION_NAME_EXCEPTIONS = rules._load_allowlist('architecture.support.function_name_allowlist')
rules.MODULE_HELPERS = rules._load_allowlist('architecture.support.module_helper_allowlist')

rules.FUNCTION_ACTIONS = {}

for action in
  ([[
abort accept acknowledge activate add address adjust advance aggregate align allocate allow animate
annotate answer append apply approve archive assert assign attach await backfill batch begin bind blend
boot broadcast build cache calculate call can cancel capture catch change check clean clear clip clone
close coerce collect combine compare compile complete compose compress conclude configure connect
consolidate consume continue convert copy correct count create crop cut debounce declare decode decorate
dedupe defer define delete deliver deny describe deserialize detach detect diff disable discard
disconnect dismiss dispatch display dispose drain draw drive drop dump edit emit enable encode enqueue
ensure enter enumerate escape estimate evaluate execute exit expand expect export extend extract fail
fetch fill filter finalize find finish fit flatten flush focus fold follow forget fork format forward
freeze gather generate get guard guess handle has hash hide highlight hydrate ignore import infer
initialize insert inspect install interrupt invert invoke is join jump keep kill land launch listen load
log lower make mark measure merge mount move normalize notify observe omit open pack pad paint parse
patch pause peek persist pick pin place play populate post prefer prepare prepend press print process
prune publish pull push put queue quote raise read reap rebuild receive reconcile redirect redraw reduce
refresh register reject release reload remove rename render reorder repair repeat replace replay reply
request require reserve reset resolve restore resume retry return reveal reverse rewrite route run save
scan schedule scroll search seek select send serialize set settle setup should show signal skip sleep
slice snapshot sort spawn split start steer stop store stream strip submit subscribe substitute suspend
swap sync take teardown throw tick toggle touch trace track trim truncate try unbind uncover undo unfold
unhide unload unmount unpack unpin unregister unsubscribe update upload use validate verify visit wait
wake walk warn watch wrap write yank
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

function rules.is_action_name(name)
  if rules.CONVENTIONAL_FUNCTION_NAMES[name] then return true end

  local word = name:match('^_*([%u]?%l+)')
  return word ~= nil and (rules.FUNCTION_ACTIONS[word:lower()] == true or name:match('^_*on_') ~= nil)
end

rules.FORWARD_CALLS = require('architecture.support.forward_call_allowlist')

rules.CLASS_HELPERS = {
  ['lua/agent/messages/ModelRequest.lua:is_admissible'] = true,
  ['lua/agent/messages/RequestUsage.lua:build_counter'] = true,
  ['lua/agent/messages/RequestUsage.lua:keep_nonzero'] = true,
  ['lua/agent/messages/citations.lua:has_text'] = true,
  ['lua/agent/messages/content.lua:render_instance'] = true,
  ['lua/agent/messages/content.lua:prefer_stored'] = true,
  ['lua/agent/models/FakeModel.lua:stream_chunk'] = true,
  ['lua/agent/models/FakeModel.lua:split_fragments'] = true,
  ['lua/agent/models/FakeModel.lua:split_pieces'] = true,
  ['lua/agent/output/Schema.lua:make_unique'] = true,
  ['lua/agent/protocols/ChatCompletions.lua:call'] = true,
  ['lua/agent/protocols/ChatCompletions.lua:extract_image'] = true,
  ['lua/agent/protocols/ChatCompletions.lua:request'] = true,
  ['lua/agent/protocols/ChatCompletions.lua:convert_response'] = true,
  ['lua/agent/protocols/ChatCompletions.lua:format_text'] = true,
  ['lua/agent/providers/Transport.lua:quote'] = true,
  ['lua/agent/providers/Transport.lua:read_lines'] = true,
  ['lua/agent/schema/Model.lua:resolve_default'] = true,
  ['lua/agent/testing/scripted.lua:build_args_check'] = true,
  ['lua/agent/testing/scripted.lua:apply_behavior'] = true,
  ['lua/agent/testing/scripted.lua:raise_deferral'] = true,
  ['lua/agent/testing/scripted.lua:pick'] = true,
  ['lua/agent/tools/Validator.lua:coerce'] = true,
  ['lua/agent/tools/Validator.lua:dedupe'] = true,
  ['lua/agent/tools/Validator.lua:build_detail'] = true,
  ['lua/agent/tools/Validator.lua:build_path'] = true,
  ['lua/agent/tools/Validator.lua:is_same'] = true,
  ['lua/agent/tools/Validator.lua:is_whole'] = true,
  ['lua/agent_ui/agent.lua:read_exported'] = true,
  ['lua/agent_ui/async.lua:drain'] = true,
  ['lua/agent_ui/async.lua:enqueue'] = true,
  ['lua/agent_ui/composer/View.lua:eases'] = true,
  ['lua/agent_ui/composer/View.lua:visible_width'] = true,
  ['lua/agent_ui/picker/SessionPicker.lua:active_agent'] = true,
  ['lua/agent_ui/picker/SessionPicker.lua:row_id'] = true,
  ['lua/agent_ui/picker/ThreadPanel.lua:panel_height'] = true,
  ['lua/agent_ui/picker/ThreadPanel.lua:visual_rows'] = true,
  ['lua/agent_ui/picker/ThreadPanel.lua:wrapped_rows'] = true,
  ['lua/agent_ui/presence.lua:signature'] = true,
  ['lua/agent_ui/servers/acp/Terminals.lua:boundary'] = true,
  ['lua/agent_ui/servers/acp/Terminals.lua:joined'] = true,
  ['lua/agent_ui/session/Admission.lua:descends'] = true,
  ['lua/agent_ui/session/Session.lua:lines_in'] = true,
  ['lua/agent_ui/session/SessionHub.lua:editor_script'] = true,
  ['lua/agent_ui/transcript/effects/Fades.lua:line_at'] = true,
  ['lua/agent_ui/transcript/effects/Flashes.lua:failed'] = true,
  ['lua/agent_ui/transcript/effects/Flashes.lua:key_of'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:error_of'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:model_of'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:open_tool'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:reply_of'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:result_of'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:scan'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:state_of'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:terminal_preview'] = true,
  ['lua/agent_ui/transcript/model/FleetMember.lua:usage_cost'] = true,
  ['lua/agent_ui/transcript/view/TranscriptView.lua:foldexpr'] = true,
  ['lua/agent_ui/transcript/view/TranscriptView.lua:foldtext'] = true,
  ['lua/agent_ui/types/elicitation.lua:list'] = true,
  ['lua/agent_ui/types/elicitation.lua:shown'] = true,
  ['lua/agent_ui/types/events.lua:schema'] = true,
  ['lua/agent_ui/types/events.lua:text_schema'] = true,
  ['lua/agent_ui/types/events.lua:tool_schema'] = true,
  ['lua/agent_ui/ui/PermissionsView.lua:ago'] = true,
  ['lua/agent_ui/ui/PermissionsView.lua:cut'] = true,
  ['lua/core/SearchFilter.lua:basename_start'] = true,
  ['lua/core/SearchFilter.lua:bonus'] = true,
  ['lua/core/SearchFilter.lua:ranges'] = true,
  ['lua/core/SearchFilter.lua:to_bytes'] = true,
  ['lua/core/editor/Extmark.lua:get_sign_definition'] = true,
  ['lua/core/editor/Extmark.lua:get_sign_priority'] = true,
  ['lua/core/editor/Window.lua:border_sides'] = true,
  ['lua/core/system/FileWatch.lua:close'] = true,
  ['lua/core/system/FileWatch.lua:inode'] = true,
  ['lua/features/LiveReload.lua:path_of'] = true,
  ['lua/surfaces/Canvas.lua:build'] = true,
  ['lua/surfaces/Canvas.lua:checked'] = true,
  ['lua/surfaces/Canvas.lua:parse_all'] = true,
  ['lua/surfaces/Canvas.lua:release'] = true,
  ['lua/surfaces/Canvas.lua:rows_of'] = true,
  ['lua/surfaces/Canvas.lua:summarize'] = true,
  ['lua/surfaces/InfoLens.lua:ask'] = true,
  ['lua/surfaces/InfoLens.lua:first_hover'] = true,
  ['lua/surfaces/InfoLens.lua:references'] = true,
  ['lua/surfaces/Picker.lua:entry'] = true,
  ['lua/surfaces/Picker.lua:one_line'] = true,
  ['lua/ui/Component.lua:clean_nil_values'] = true,
  ['lua/ui/declare_component.lua:declare_component'] = true,
  ['lua/ui/declare_component.lua:declare_composite_component'] = true,
  ['lua/ui/declare_component.lua:declare_element_component'] = true,
  ['lua/ui/declare_component.lua:resolve'] = true,
  ['lua/ui/markdown/Renderer.lua:capture_option'] = true,
  ['lua/ui/markdown/Renderer.lua:count'] = true,
  ['lua/ui/markdown/Renderer.lua:group_of'] = true,
  ['lua/ui/markdown/Renderer.lua:highlight'] = true,
  ['lua/ui/markdown/Renderer.lua:inline_text'] = true,
  ['lua/ui/markdown/Renderer.lua:register_aliases'] = true,
  ['lua/ui/notifier/Stack.lua:clip'] = true,
  ['lua/ui/notifier/Stack.lua:split_wide'] = true,
  ['lua/ui/notifier/Stack.lua:wrap'] = true,
  ['lua/ui/pixel/Backdrop.lua:invalidate_all'] = true,
  ['lua/ui/pixel/Backdrop.lua:listen'] = true,
  ['lua/ui/pixel/Backdrop.lua:no_key'] = true,
  ['lua/ui/pixel/Backdrop.lua:overlap'] = true,
  ['lua/ui/pixel/Backdrop.lua:schedule'] = true,
  ['lua/ui/pixel/Backdrop.lua:signature_of'] = true,
  ['lua/ui/pixel/Backdrop.lua:visible_pixels'] = true,
  ['lua/ui/shimmer.lua:head'] = true,
  ['lua/ui/shimmer.lua:step_at'] = true,
}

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
  islist = true,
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

rules.WIRE_FIELDS = { _meta = true }

rules.PASCAL_EXEMPT = '%.calculators%.'

function rules.prefix(name, prefix)
  return name == prefix or name:sub(1, #prefix + 1) == prefix .. '.'
end

return rules
