local schema = require('agent.schema')
local json = require('core.utils.json')
local unions = require('agent.messages.unions')
local ModelRequest = require('agent.messages.ModelRequest')
local ModelResponse = require('agent.messages.ModelResponse')

local messages = {}

messages.unions = unions
messages.history = schema.list(schema.tagged('kind', { ModelRequest, ModelResponse }))

function messages.load(doc, env)
  return schema.load(messages.history, doc, env)
end

function messages.dump(history)
  return schema.dump(messages.history, history)
end

function messages.load_json(text, env)
  local ok, doc = pcall(json.decode, text)

  if not ok then return nil, { {} } end

  return messages.load(doc, env)
end

function messages.dump_json(history)
  return json.encode(messages.dump(history))
end

return messages
