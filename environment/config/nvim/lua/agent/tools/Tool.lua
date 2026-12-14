local Object = require('core.Object')
local Declaration = require('agent.tools.Declaration')

---@class agent.tools.Tool : core.Object
---@field name string
---@field run fun(arguments: table, call: agent.messages.ToolCallBlock, context: agent.run.DeadlineContext): any
---@field check? fun(arguments: table, call: agent.messages.ToolCallBlock)
---@field validator? agent.tools.Validator
---@field max_retries? integer
---@field sequential boolean
---@field requirement_kind? 'approval'|'external_result'
---@field timeout? number
---@field declaration? agent.tools.Declaration
local Tool = Object:extend()

function Tool:_resolve_requirement_kind(spec)
  local kind = spec.requirement_kind
  local approval = spec.requires_approval == true
  local external = spec.requires_external_result == true

  assert(kind == nil or kind == 'approval' or kind == 'external_result', 'Unknown tool requirement kind')
  assert(
    not (approval and (external or kind == 'external_result') or external and kind == 'approval'),
    'A tool cannot require approval and an external result'
  )

  return kind or (approval and 'approval' or external and 'external_result' or nil)
end

function Tool:constructor(spec)
  local declaration = spec.declaration ~= nil and Declaration.coerce(spec.declaration) or nil
  assert(not declaration or declaration.name == spec.name, 'Tool declaration name must match the registered tool name')

  return {
    name = spec.name,
    run = spec.run,
    check = spec.check,
    validator = spec.validator,
    max_retries = spec.max_retries,
    sequential = spec.sequential == true,
    requirement_kind = self:_resolve_requirement_kind(spec),
    timeout = spec.timeout,
    declaration = declaration,
  }
end

function Tool:get_required_resolution_kind()
  return self.requirement_kind
end

return Tool
