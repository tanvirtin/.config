local Agent = require('agent.Agent')
local env = require('agent.testing.env')
local FakeModel = require('agent.models.FakeModel')
local outputs = require('agent.output')
local JsonSchemaProcessor = require('agent.output.JsonSchemaProcessor')

local eq = assert.are.same

describe('output.JsonSchemaProcessor:', function()
  local schema = {
    type = 'object',
    required = { 'findings', 'ok' },
    additionalProperties = false,
    properties = {
      ok = { type = 'boolean' },
      findings = {
        type = 'array',
        items = {
          type = 'object',
          required = { 'path', 'line', 'confidence' },
          additionalProperties = false,
          properties = {
            path = { type = 'string', minLength = 1 },
            line = { type = 'integer', minimum = 1 },
            confidence = { type = 'string', enum = { 'low', 'medium', 'high' } },
          },
        },
      },
    },
  }

  it('validates matching JSON and strips optional markdown json fences', function()
    local processor = JsonSchemaProcessor(schema)
    local raw = '```json\n{"ok":true,"findings":[{"path":"init.lua","line":12,"confidence":"high"}]}\n```'

    local value, details = processor:validate(raw)

    eq(nil, details)
    eq({ ok = true, findings = { { path = 'init.lua', line = 12, confidence = 'high' } } }, value)
    eq({ kind = 'object', name = 'json_schema', value = value }, processor:execute(value))
  end)

  it('reports invalid JSON with json_invalid so truncated outputs are detected', function()
    local processor = JsonSchemaProcessor(schema)

    local value, details = processor:validate('{"ok": true')

    eq(nil, value)
    eq('json_invalid', details[1].type)
  end)

  it('reports missing fields, wrong types, enum violations, and forbidden extra properties with exact paths', function()
    local processor = JsonSchemaProcessor(schema)
    local raw = '{"ok":"yes","extra":1,"findings":[{"path":"","line":1.5,"confidence":"certain"}]}'

    local value, details = processor:validate(raw)

    eq(nil, value)
    local by_type = {}
    for _, detail in ipairs(details) do
      by_type[detail.type] = detail.loc
    end

    eq({ 'ok' }, by_type.type_error)
    eq({ 'extra' }, by_type.extra_forbidden)
    eq({ 'findings', 1, 'path' }, by_type.string_too_short)
    eq({ 'findings', 1, 'confidence' }, by_type.enum)
  end)

  it('plugs into agent.output.build_json_schema as a structured text output', function()
    local built =
      outputs.build_json_schema({ type = 'object', required = { 'x' }, properties = { x = { type = 'integer' } } })

    eq(true, built:is_structured_text())
    eq({ x = 7 }, built.text:validate('{"x": 7}'))
  end)

  it('preserves valid JSON false through Agent and Run without triggering a retry', function()
    local model = FakeModel({
      name = 'bool-test',
      leader = true,
      script = { requests = 0 },
      env = env.freeze(),
      turns = { { blocks = { { text = 'false' } } } },
    })
    local result = Agent({
      model = model,
      output = outputs.build_json_schema({ type = 'boolean' }),
      max_retries = { output = 1 },
    }):run('is it broken?')

    eq('completed', result.status)
    eq({ kind = 'object', name = 'json_schema', value = false }, result.output)
  end)
end)
