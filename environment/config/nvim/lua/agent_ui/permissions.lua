local lazy = require('core.lazy')

local text = lazy('core.text')
local compact = lazy('compact')
local fs = lazy('core.system.fs')
local str = lazy('core.utils.str')
local async = lazy('agent_ui.async')
local tools = lazy('nvim_mcp.tools')
local json = lazy('core.utils.json')
local object = lazy('core.utils.object')
local permission = require('agent_ui.types.permission')
local read_only = lazy('agent_ui.permission_rules.read_only')

local DECISION = permission.DECISION

local permissions = {}

permissions.MCP_NAME = 'nvim'

permissions.EXEC_GRANT = { lua = true, ex = true, ui_keys = true, shell = true }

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

  return tools.risk(name) or 'exec'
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

function permissions._is_destructive(request)
  if type(request) ~= 'table' then return false end

  local name = permissions.tool_name(request.tool)

  if name ~= nil then return tools.always_ask(name) end

  return type(request.tool) == 'string' and tools.always_ask(request.tool)
end

function permissions.choices(request)
  local choices = {}
  local has_allow, has_always, reject_at = false, false, nil

  for _, choice in ipairs(request and request.choices or {}) do
    if KINDS[choice.kind] and #choices < permissions.MAX_CHOICES then
      if choice.kind == DECISION.allow_once then has_allow = true end
      if choice.kind == DECISION.allow_always then has_always = true end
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

  if
    has_allow
    and not has_always
    and not permissions._is_destructive(request)
    and #choices < permissions.MAX_CHOICES
  then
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

function permissions.offers(request, kind)
  for _, choice in ipairs(request and request.choices or {}) do
    if choice.kind == kind then return true end
  end

  return false
end

local WIDTH = 160

function permissions._count_lines(text)
  local _, newlines = text:gsub('\n', '')

  return newlines + 1
end

function permissions.describe(request)
  local input = request.input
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

      if request.tool:find(path, 1, true) then
        return compact.line(request.tool .. (size and (' (' .. size .. ')') or ''), WIDTH)
      end

      detail = path .. (size and (' (' .. size .. ')') or '')
    else
      detail = object.inspect(input, { newline = ' ', indent = '' })
    end
  elseif input ~= nil and input ~= json.null then
    detail = tostring(input)
  end

  return compact.line(request.tool .. (detail and (': ' .. detail) or ''), WIDTH)
end

local Grants = {}

Grants.__index = Grants

function Grants:granted(tool)
  return self[tool] == true
end

function Grants:grant(tool)
  self[tool] = true
end

function permissions.new(opts)
  opts = opts or {}

  local own = setmetatable({}, Grants)
  local allow_once = permission.decision(DECISION.allow_once)

  return function(request)
    local grants = request.grants or own
    local tier = permissions.tier(request.tool)
    local name = permissions.tool_name(request.tool)
    local destructive = permissions._is_destructive(request)
    local held = opts.allow_exec == false and permissions.EXEC_GRANT[name or request.tool] == true

    if not destructive then
      if not held and opts.auto_allow and opts.auto_tools and opts.auto_tools[request.tool] then return allow_once end
      if tier == 'read' or (tier and opts.auto_allow and not held) then return allow_once end
      if grants:granted(permissions.grant_key(request.tool)) then return allow_once end
      if tier == nil and opts.allow_read_only_shell and read_only.allows(request) then return allow_once end
    end

    if not opts.ask then return permission.decision(DECISION.reject_once) end

    local function decide(value)
      local decision = permission.decision(value)

      if decision.kind ~= DECISION.allow_always then return decision end
      if destructive then return allow_once end
      if permissions.offers(request, DECISION.allow_always) then return decision end

      local key = permissions.grant_key(request.tool)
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
    async.detach(function()
      local value, err = async.await(answer)
      decided:set_result(decide(not err and value or DECISION.reject_once))
    end)

    return decided
  end
end

return permissions
