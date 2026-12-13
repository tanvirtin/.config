local outputs = require('agent.output')
local scripted = require('agent.testing.scripted')
local TextProcessor = require('agent.output.TextProcessor')
local ObjectProcessor = require('agent.output.ObjectProcessor')

local registry = {}

function registry._build_answer(env, with_output_function)
  return ObjectProcessor({
    name = 'Answer',
    model = scripted.build_model({ x = 'int' }),
    env = env,
    output_function = with_output_function and scripted.describe_x or nil,
    output_function_name = with_output_function and 'describe_x' or nil,
  })
end

function registry._build_choice(env)
  return ObjectProcessor({ name = 'Choice', model = scripted.build_model({ label = 'str' }), env = env })
end

function registry.build(config, env)
  local mode = config.mode
  local spec = {
    allows_none = config.allows_none,
    allows_pause = config.deferred,
    tools = {},
  }

  if mode == 'text' then
    return outputs.build_text({ allows_none = config.allows_none, allows_pause = config.deferred })
  end

  if mode == 'tool' then spec.tools = { { processor = registry._build_answer(env) } } end

  if mode == 'tool_or_text' then
    spec.tools = { { processor = registry._build_answer(env) } }
    spec.text = TextProcessor()
  end

  if mode == 'tools2' then
    spec.tools = {
      { name = 'answer', processor = registry._build_answer(env) },
      { name = 'choice', processor = registry._build_choice(env) },
    }
  end

  if mode == 'function' then spec.tools = { { processor = registry._build_answer(env, true) } } end

  if mode == 'native' or mode == 'prompted' then spec.text = registry._build_answer(env) end

  if mode == 'image' then spec.allows_image = true end

  return outputs.build(spec)
end

return registry
