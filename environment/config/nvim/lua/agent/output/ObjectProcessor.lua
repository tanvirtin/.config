local Object = require('core.Object')
local errors = require('agent.errors')
local Validator = require('agent.tools.Validator')

---@class agent.output.ObjectProcessor : core.Object
---@field label string
---@field name string
---@field validator agent.tools.Validator
---@field fn? fun(value: table): any
local ObjectProcessor = Object:extend()

function ObjectProcessor:constructor(options)
  return {
    label = options.fn_name or options.name,
    name = options.name,
    validator = Validator(options.model, options.env),
    fn = options.fn,
  }
end

function ObjectProcessor:validate(raw)
  local values, details = self.validator:check(raw)

  if not values then return nil, details end

  return self.validator:create_instance(values), nil
end

function ObjectProcessor:execute(instance)
  if not self.fn then return { kind = 'object', name = self.name, value = instance } end

  local ok, result = pcall(self.fn, instance)

  if not ok then error(result, 0) end

  if type(result) == 'table' and result.kind then return result end

  if type(result) == 'string' then return { kind = 'text', value = result } end

  errors.raise('UserError', 'an output function must return text or an output')
end

return ObjectProcessor
