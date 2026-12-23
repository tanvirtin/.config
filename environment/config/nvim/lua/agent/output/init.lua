local Schema = require('agent.output.Schema')
local NoneProcessor = require('agent.output.NoneProcessor')
local TextProcessor = require('agent.output.TextProcessor')
local JsonSchemaProcessor = require('agent.output.JsonSchemaProcessor')

local output = {}

function output.build(spec)
  spec.none = NoneProcessor()

  return Schema(spec)
end

function output.build_text(options)
  options = options or {}

  return output.build({
    text = TextProcessor(),
    allows_none = options.allows_none,
    allows_pause = options.allows_pause,
  })
end

function output.build_json_schema(schema, options)
  options = options or {}

  return output.build({
    text = JsonSchemaProcessor(schema, options),
    allows_none = options.allows_none,
    allows_pause = options.allows_pause,
  })
end

return output
