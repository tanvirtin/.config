local feedback = require('agent.run.feedback')
local render = require('agent.messages.render')
local arguments = require('agent.tools.arguments')
local RequestUsage = require('agent.messages.RequestUsage')

local tokens = {}

local OVERHEAD = 50

function tokens.of_text(text)
  if text == nil or text == '' then return 0 end

  local trimmed = text:match('^%s*(.-)%s*$')
  local runs = 0

  for _ in trimmed:gmatch('[%s",.:]+') do
    runs = runs + 1
  end

  return runs + 1
end

function tokens.value_text(value)
  if value == nil or value == vim.NIL then return '' end

  if type(value) == 'string' then return value end

  return feedback.json(value)
end

function tokens.return_text(block)
  local value = block.content
  local response = tokens.value_text(value)

  if block.outcome == 'failed' or block.outcome == 'retried' then
    local shown = response

    if block.outcome == 'retried' and value ~= nil and type(value) ~= 'string' then shown = value end

    return '{"error":' .. feedback.json(shown) .. '}'
  end

  return response
end

function tokens.args_text(args)
  if args == nil or args == '' then return '{}' end

  if type(args) ~= 'string' then return render.json(args) end

  local value, detail = arguments.decode(args)

  if detail then return render.json({ INVALID_JSON = args }) end

  return render.json(value)
end

local REQUEST = {
  prompt = function(block)
    if type(block.content) == 'string' then return tokens.of_text(block.content) end

    return 0
  end,
  ['system-prompt'] = function(block)
    return tokens.of_text(block.content)
  end,
  ['tool-return'] = function(block)
    return tokens.of_text(tokens.return_text(block))
  end,
  ['retry-feedback'] = function(block)
    return tokens.of_text(feedback.text(block))
  end,
}

local function call_tokens(block)
  return 1 + tokens.of_text(tokens.args_text(block.args))
end

local RESPONSE = {
  text = function(block)
    return tokens.of_text(block.content)
  end,
  thinking = function(block)
    return tokens.of_text(block.content)
  end,
  ['tool-call'] = call_tokens,
  ['native-tool-call'] = call_tokens,
  ['native-tool-return'] = function(block)
    return tokens.of_text(tokens.return_text(block))
  end,
  file = function(block)
    return #block.content.data
  end,
}

function tokens.estimate(messages, response)
  local input, output = OVERHEAD, 0

  for _, message in ipairs(messages) do
    if message.kind == 'request' then
      for _, block in ipairs(message.blocks) do
        local count = REQUEST[block.block_kind]

        input = input + (count and count(block) or 0)
      end
    else
      for _, block in ipairs(message.blocks) do
        local count = RESPONSE[block.block_kind]

        output = output + (count and count(block) or 0)
      end
    end
  end

  for _, block in ipairs(response.blocks) do
    local count = RESPONSE[block.block_kind]

    output = output + (count and count(block) or 0)
  end

  return RequestUsage({ input_tokens = input, output_tokens = output })
end

return tokens
