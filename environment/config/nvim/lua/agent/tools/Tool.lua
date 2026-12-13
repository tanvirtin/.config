local Object = require('core.Object')
local Declaration = require('agent.tools.Declaration')

---@class agent.tools.Tool : core.Object
---@field name string
---@field run fun(arguments: table, call: agent.messages.ToolCallBlock, context: agent.run.DeadlineContext): any
---@field check? fun(arguments: table, call: agent.messages.ToolCallBlock)
---@field validator? agent.tools.Validator
---@field max_retries? integer
---@field sequential boolean
---@field requires_approval boolean
---@field requires_external_result boolean
---@field timeout? number
---@field declaration? agent.tools.Declaration
local Tool = Object:extend()

function Tool:constructor(spec)
  return {
    name = spec.name,
    run = spec.run,
    check = spec.check,
    validator = spec.validator,
    max_retries = spec.max_retries,
    sequential = spec.sequential == true,
    requires_approval = spec.requires_approval == true,
    requires_external_result = spec.requires_external_result == true,
    timeout = spec.timeout,
    declaration = spec.declaration ~= nil and Declaration.coerce(spec.declaration) or nil,
  }
end

function Tool:get_execution_kind()
  if self.requires_external_result then return 'external_result' end

  if self.requires_approval then return 'approval' end

  return 'function'
end

return Tool
