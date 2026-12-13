local Object = require('core.Object')
local Declaration = require('agent.tools.Declaration')

---@class agent.tools.Tool : core.Object
---@field name string
---@field run fun(args: table, call: table, context: agent.run.DeadlineContext): any
---@field check? fun(args: table)
---@field validator? agent.tools.Validator
---@field max_retries? integer
---@field sequential boolean
---@field requires_approval boolean
---@field external boolean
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
    external = spec.external == true,
    timeout = spec.timeout,
    declaration = spec.declaration ~= nil and Declaration.coerce(spec.declaration) or nil,
  }
end

function Tool:get_execution_kind()
  if self.external then return 'external' end

  if self.requires_approval then return 'unapproved' end

  return 'function'
end

return Tool
