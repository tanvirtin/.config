local content = require('agent_ui.transcript.model.content')

local actions = {}

local handlers = {}

function actions.bind(key, handler)
  handlers[key] = handler

  return actions
end

function actions.unbind(key)
  handlers[key] = nil

  return actions
end

function actions.reset()
  handlers = {}

  return actions
end

function actions.find(block, key, ctx)
  if not block then return nil end

  for _, action in ipairs(content.actions(block)) do
    if action.key == key and (not action.when or action.when(block, ctx)) then return action end
  end

  return nil
end

function actions.run(view, block, key, ctx)
  local action = actions.find(block, key, ctx)

  if not action then return { handled = false } end

  local handler = action.handler or handlers[action.key]

  if not handler then return { handled = false } end

  local result, err = handler(view, block, ctx)
  return { handled = true, result = result }, err
end

return actions
