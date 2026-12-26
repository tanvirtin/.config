local lazy = require('core.lazy')

local text = lazy('core.text')
local compact = lazy('compact')
local fs = lazy('core.system.fs')
local str = lazy('core.utils.str')
local async = lazy('agent_ui.async')
local tools = lazy('nvim_mcp.tools')
local json = lazy('core.utils.json')
local policy = require('acp.policy')
local object = lazy('core.utils.object')
local permission = require('agent_ui.types.permission')
local read_only = lazy('agent_ui.permissions.read_only')

local DECISION = permission.DECISION

local permissions = {}

permissions.MCP_NAME = 'nvim'

local PREFIX = 'mcp__' .. permissions.MCP_NAME .. '__'
local SCOPED = '^mcp__' .. permissions.MCP_NAME .. '_h%d+__(.+)$'

function permissions.tool_name(tool_name)
  if type(tool_name) ~= 'string' then return nil end

  local name = tool_name:match(SCOPED)

  if name then return name end
  if tool_name:sub(1, #PREFIX) == PREFIX then return tool_name:sub(#PREFIX + 1) end
end

function permissions.grant_key(tool_name)
  local name = permissions.tool_name(tool_name)

  return name and PREFIX .. name or tool_name
end

function permissions.tier(tool_name)
  local name = permissions.tool_name(tool_name)

  if not name then return nil end

  return tools.risk(name) or policy.RISK.exec
end

permissions.CHOICES = {
  { key = '1', kind = DECISION.allow_once, label = 'Allow once' },
  { key = '2', kind = DECISION.allow_always, label = 'Allow always (this session)' },
  { key = '3', kind = DECISION.reject_once, label = 'Reject' },
}

permissions.MAX_CHOICES = 9

local KINDS = {
  [DECISION.allow_once] = true,
  [DECISION.allow_always] = true,
  [DECISION.reject_once] = true,
  [DECISION.reject_always] = true,
}

function permissions._has_kind(request, kind)
  for _, choice in ipairs(type(request) == 'table' and request.choices or {}) do
    if choice.kind == kind then return true end
  end

  return false
end

function permissions.offers(request, kind)
  local found = false
  for _, choice in ipairs(type(request) == 'table' and request.choices or {}) do
    if choice.kind == kind then
      if found then return false end
      found = true
    end
  end

  return found
end

function permissions.resolve_subject(request, opts)
  opts = opts or {}
  local tool = type(request) == 'table' and type(request.tool) == 'string' and request.tool or ''
  local editor_name = permissions.tool_name(tool)
  local is_editor = editor_name ~= nil
  local bare_name = editor_name or (tool ~= '' and tool or nil)
  local known_risk = bare_name and tools.risk(bare_name) or nil
  local is_native = not is_editor and (known_risk ~= nil or tool == 'shell')
  local destructive = bare_name ~= nil and tools.always_ask(bare_name)
  local requires_choice = type(request) == 'table' and (request.category == 'switch_mode' or tool == 'ExitPlanMode')

  local risk
  if destructive then
    risk = policy.RISK.destructive
  elseif is_editor then
    risk = known_risk or policy.RISK.exec
  elseif known_risk then
    risk = known_risk
  elseif type(request) == 'table' and request.category == 'edit' then
    risk = policy.RISK.write
  elseif opts.allow_read_only_shell == true and read_only.allows(request) then
    risk = policy.RISK.read
  else
    risk = policy.RISK.exec
  end

  return {
    name = bare_name or '',
    grant_key = tool ~= '' and permissions.grant_key(tool) or nil,
    risk = risk,
    is_editor = is_editor,
    is_native = is_native,
    requires_choice = requires_choice,
  }
end

function permissions.get_ceiling(opts, session)
  opts = opts or {}
  local ceiling = opts.ceiling or (type(session) == 'table' and session.ceiling) or policy.DEFAULT_CEILING

  if opts.read_only == true or (type(session) == 'table' and session.read_only == true) then
    ceiling = policy.clip(ceiling, policy.PRESETS.plan)
  end
  if opts.allow_exec == false then ceiling = policy.clip(ceiling, policy.PRESETS.accept_edits) end

  return ceiling
end

function permissions.get_effective(session, opts, subject)
  opts = opts or {}
  local mode_map = type(session) == 'table' and type(session.agent) == 'table' and session.agent.modes or nil
  local raw_mode = type(session) == 'table' and type(session.mode) == 'function' and session:mode() or nil
  local mode = policy.resolve_mode(raw_mode, mode_map)
  local ceiling = permissions.get_ceiling(opts, session)
  local base = policy.get_preset(mode)

  if
    opts.auto_allow == true
    and mode ~= policy.MODE.plan
    and subject ~= nil
    and (subject.is_editor or (opts.auto_native == true and subject.is_native))
  then
    base.write = policy.ACTION.allow
    base.exec = policy.ACTION.allow
  end

  return policy.clip(base, ceiling)
end

function permissions.evaluate(request, opts, own)
  opts = opts or {}
  local session = type(request) == 'table' and request.session or nil
  local subject = permissions.resolve_subject(request, opts)
  local effective = permissions.get_effective(session, opts, subject)
  local offered = type(request) == 'table' and request.choices and #request.choices > 0
  local unique_allow = not offered or permissions.offers(request, DECISION.allow_once)
  local has_always = offered and permissions._has_kind(request, DECISION.allow_always)

  local verdict = policy.evaluate(effective, subject, {
    grants = type(request) == 'table' and request.grants or own,
    can_auto_allow = unique_allow,
    can_grant_session = unique_allow and not has_always,
  })

  return { verdict = verdict, subject = subject, effective = effective }
end

function permissions.choices(request)
  local choices = {}
  local reject_at
  for _, choice in ipairs(request and request.choices or {}) do
    if KINDS[choice.kind] and #choices < permissions.MAX_CHOICES then
      if not reject_at and (choice.kind == DECISION.reject_once or choice.kind == DECISION.reject_always) then
        reject_at = #choices + 1
      end
      choices[#choices + 1] = {
        kind = choice.kind,
        label = choice.label or choice.kind,
        option = choice.option,
      }
    end
  end

  if #choices == 0 then return permissions.CHOICES end

  local verdict = permissions.evaluate(request).verdict
  if verdict.can_grant_session and #choices < permissions.MAX_CHOICES then
    table.insert(choices, reject_at or (#choices + 1), {
      kind = DECISION.allow_always,
      label = 'Allow always (this session)',
    })
  end

  for i, choice in ipairs(choices) do
    choice.key = tostring(i)
  end

  return choices
end

local WIDTH = 160

function permissions._count_lines(value)
  local _, newlines = value:gsub('\n', '')

  return newlines + 1
end

function permissions.describe(request)
  local input = request.input
  local tool = request.tool ~= '' and request.tool or request.title or 'Tool'
  local detail

  if type(input) == 'table' then
    local code = input.code or input.command or input.CommandLine
    local file_path = input.file_path or input.Path

    if type(code) == 'string' then
      local lines = permissions._count_lines(str.trim(code))
      detail = str.split(str.trim(code), '\n', { plain = true })[1]
        .. (lines > 1 and ' (+' .. text.plural(lines - 1, 'line') .. ')' or '')
    elseif type(file_path) == 'string' then
      local content = input.content or input.new_string or input.Content or input.Replacement

      local path = fs.display(file_path)
      local size = type(content) == 'string' and text.plural(permissions._count_lines(content), 'line') or nil

      if tool:find(path, 1, true) then return compact.line(tool .. (size and (' (' .. size .. ')') or ''), WIDTH) end

      detail = path .. (size and (' (' .. size .. ')') or '')
    else
      detail = object.inspect(input, { newline = ' ', indent = '' })
    end
  elseif input ~= nil and input ~= json.null then
    detail = tostring(input)
  end

  return compact.line(tool .. (detail and (': ' .. detail) or ''), WIDTH)
end

function permissions.format_policy(effective)
  return policy.format(effective)
end

local Grants = {}

Grants.__index = Grants

function Grants:granted(tool)
  return self[tool] == true
end

function Grants:grant(tool)
  self[tool] = true
end

local Policy = {}

Policy.__index = Policy

function Policy:get_effective(session)
  return permissions.get_effective(session, self.opts)
end

function Policy:check_auto(request)
  local verdict = permissions.evaluate(request, self.opts, self.own).verdict
  if verdict.action == policy.ACTION.allow then return permission.decision(DECISION.allow_once) end

  if verdict.action == policy.ACTION.deny then
    local offered = type(request) == 'table' and request.choices and #request.choices > 0
    if not offered or permissions.offers(request, DECISION.reject_once) then
      return permission.decision(DECISION.reject_once)
    end
    return permission.decision(DECISION.cancelled)
  end

  return nil
end

function Policy:__call(request)
  local auto = self:check_auto(request)
  if auto then return auto end

  local opts = self.opts
  if not opts.ask then return permission.decision(DECISION.reject_once) end

  local grants = request.grants or self.own
  local offered = request.choices and #request.choices > 0
  local allow_once = permission.decision(DECISION.allow_once)

  local function decide(value)
    local decision = permission.decision(value)

    if decision.kind ~= DECISION.allow_always then return decision end
    local verdict_result = permissions.evaluate(request, opts, self.own)
    local verdict, subject = verdict_result.verdict, verdict_result.subject
    if subject.risk == policy.RISK.destructive then return allow_once end
    if offered then
      if decision.option or permissions.offers(request, decision.kind) then return decision end
      if not verdict.can_grant_session then return permission.decision(DECISION.cancelled) end
    elseif not verdict.can_grant_session then
      return permission.decision(DECISION.cancelled)
    end

    local key = subject.grant_key
    if request.defer_grant then
      request.defer_grant(key)
    else
      grants:grant(key)
    end

    return allow_once
  end

  local answer = opts.ask(request)

  if not async.is_awaitable(answer) then return decide(answer) end

  local decided = async.Future.new()

  decided.dismiss = answer.dismiss
  decided.refresh = answer.refresh
  async.detach(function()
    local value, err = async.await(answer)
    decided:set_result(decide(not err and value or DECISION.reject_once))
  end)

  return decided
end

function permissions.new(opts)
  return setmetatable({ opts = opts or {}, own = setmetatable({}, Grants) }, Policy)
end

return permissions
