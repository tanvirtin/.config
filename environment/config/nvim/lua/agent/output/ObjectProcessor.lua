local Object = require('core.Object')
local errors = require('agent.errors')
local Validator = require('agent.tools.Validator')

---@class agent.output.ObjectProcessor : core.Object
---@field display_name string
---@field name string
---@field validator agent.tools.Validator
---@field output_function? fun(value: table): any
local ObjectProcessor = Object:extend()

function ObjectProcessor:constructor(options)
  return {
    display_name = options.output_function_name or options.name,
    name = options.name,
    validator = Validator(options.model, options.env),
    output_function = options.output_function,
  }
end

function ObjectProcessor:validate(raw)
  local values, details = self.validator:check(raw)

  if not values then return nil, details end

  return self.validator:create_instance(values), nil
end

function ObjectProcessor:execute(instance)
  if not self.output_function then return { kind = 'object', name = self.name, value = instance } end

  local ok, result = pcall(self.output_function, instance)

  if not ok then error(result, 0) end

  if type(result) == 'table' and result.kind then return result end

  if type(result) == 'string' then return { kind = 'text', value = result } end

  errors.raise('InputRejected', 'an output function must return text or an output')
end

return ObjectProcessor
