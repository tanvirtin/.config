local Object = require('core.Object')
local object = require('core.utils.object')
local Model = require('agent.models.Model')
local compaction = require('agent.acp.compaction')
local SystemPromptBlock = require('agent.messages.SystemPromptBlock')

local CompactingModel = Object:extend()

function CompactingModel:constructor(model, system_prompt, context_window)
  return {
    model = model,
    system_prompt = system_prompt,
    context_window = context_window,
    is_local_model = Model.is_local_model(model),
    replay_reasoning = Model.should_replay_reasoning(model),
  }
end

function CompactingModel:get_model_route()
  return Model.get_route(self.model)
end

function CompactingModel:get_model_name()
  return Model.get_name(self.model)
end

function CompactingModel:get_provider_name()
  return Model.get_provider(self.model)
end

function CompactingModel:is_local()
  return self.is_local_model
end

function CompactingModel:get_context_window()
  return self.context_window or Model.get_context_window_of(self.model)
end

function CompactingModel:get_endpoint_key()
  return Model.get_endpoint_key_of(self.model)
end

function CompactingModel:begin()
  return self.model:begin()
end

function CompactingModel:_ensure_system_prompt(view, original)
  local system_prompt = self.system_prompt
  local head = view[1]
  if not system_prompt or not head or head.kind ~= 'request' then return view end

  local block = head.blocks[1]
  if block and block.block_kind == 'system-prompt' and block.content == system_prompt then return view end

  if view == original then
    local copied = {}
    for index = 1, #original do
      copied[index] = original[index]
    end
    view = copied
  end

  local request = object.deep_copy(head)
  if block and block.block_kind == 'system-prompt' then table.remove(request.blocks, 1) end
  table.insert(request.blocks, 1, SystemPromptBlock({ content = system_prompt }))
  view[1] = request

  return view
end

function CompactingModel._is_context_overflow(err)
  if type(err) ~= 'table' or err.kind ~= 'ProviderRequestFailed' or err.status ~= 400 or err.partial_response then
    return false
  end
  local body = (err.response_body or err.detail or err.message or ''):lower()
  return body:find('context_length_exceeded', 1, true)
    or body:find('exceed_context_size', 1, true)
    or body:find('context length', 1, true)
    or body:find('context window', 1, true)
end

function CompactingModel:request(history, settings, options)
  local view = self.context_window
      and compaction.build_history(history, self.system_prompt, self.context_window, {
        is_local = self.is_local_model,
        replay_reasoning = self.replay_reasoning,
      })
    or history

  view = self:_ensure_system_prompt(view, history)
  local ok, response = pcall(self.model.request, self.model, view, settings, options)
  if ok then return response end

  local stream = options and options.stream
  if not CompactingModel._is_context_overflow(response) or (stream and #stream.response.blocks > 0) then
    error(response, 0)
  end

  local reduced = compaction.reduce_history(view, self.system_prompt, self.replay_reasoning)
  if not reduced then error(response, 0) end
  return self.model:request(self:_ensure_system_prompt(reduced, view), settings, options)
end

function CompactingModel.wrap(model, system_prompt, context_window)
  if not context_window and not system_prompt then return model end

  return CompactingModel(model, system_prompt, context_window)
end

return CompactingModel
