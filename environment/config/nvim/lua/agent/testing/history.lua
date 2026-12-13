local render = require('agent.messages.render')
local TextBlock = require('agent.messages.TextBlock')
local PromptBlock = require('agent.messages.PromptBlock')
local ModelRequest = require('agent.messages.ModelRequest')
local ModelResponse = require('agent.messages.ModelResponse')
local ToolCallBlock = require('agent.messages.ToolCallBlock')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')

local history = {}

local BUILDERS = {
  user = function(value, env)
    return ModelRequest({ blocks = { PromptBlock({ content = value }, env) } }, env)
  end,
  assistant = function(value, env)
    return ModelResponse({ blocks = { TextBlock({ content = value }, env) } }, env)
  end,
  assistant_call = function(value, env)
    local args = value.args

    if type(args) ~= 'string' then args = render.format_json(args or {}) end

    local call = ToolCallBlock({ tool_name = value.name, raw_arguments = args, tool_call_id = value.id }, env)

    return ModelResponse({ blocks = { call } }, env)
  end,
  tool_return = function(value, env)
    local block = ToolReturnBlock({ tool_name = value.name, content = value.content, tool_call_id = value.id }, env)

    return ModelRequest({ blocks = { block } }, env)
  end,
}

function history.build(items, env)
  local history = {}

  for index, item in ipairs(items) do
    for key, builder in pairs(BUILDERS) do
      if item[key] ~= nil then history[index] = builder(item[key], env) end
    end
  end

  return history
end

return history
