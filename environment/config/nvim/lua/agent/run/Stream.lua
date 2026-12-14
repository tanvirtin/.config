local object = require('core.utils.object')
local Usage = require('agent.Usage')
local Object = require('core.Object')
local ModelResponse = require('agent.messages.ModelResponse')

---@class agent.run.Stream : core.Object
---@field run agent.run.Run
---@field response agent.messages.ModelResponse
---@field output_candidate_announced boolean
---@field interleaved? boolean
---@field closed_blocks table<integer, boolean>
local Stream = Object:extend()

function Stream:constructor(run)
  return {
    run = run,
    output_candidate_announced = false,
    closed_blocks = {},
    response = ModelResponse({
      blocks = {},
      model_name = '',
      run_id = run.run_id,
      conversation_id = run.conversation_id,
    }, run.env),
  }
end

function Stream:_check_usage_limits()
  local usage = Usage(self.run.usage)
  usage:add_response(self.response.usage)
  self.run.limits:check_tokens(usage)
  self.run.limits:check_per_request_input_tokens(self.response.usage.input_tokens)
end

function Stream:close_block(index, next_kind)
  local block = self.response.blocks[index]
  if not block or self.closed_blocks[index] then return end
  self.closed_blocks[index] = true
  local kind = block.block_kind
  if kind == 'text' or kind == 'thinking' or kind == 'tool-call' or kind == 'native-tool-call' then
    self.run:emit('block_ended', { index = index - 1, block = object.deep_copy(block), next_block_kind = next_kind })
  end
end

function Stream:start(block, interleaved)
  self.interleaved = interleaved
  local blocks = self.response.blocks
  local previous = blocks[#blocks]
  local index = #blocks
  local schema = self.run.agent.output
  local kind = block.block_kind
  local output = kind == 'tool-call' and schema.tools[block.tool_name]
  if output then block.tool_kind = 'output' end
  blocks[index + 1] = block
  self:_check_usage_limits()
  if not interleaved then self:close_block(index, kind) end
  self.run:emit(
    'block_started',
    { index = index, block = object.deep_copy(block), previous_block_kind = previous and previous.block_kind }
  )
  local route = kind == 'tool-call' and self.run.manager:get_tool_call_route(block.tool_name)
  local deferred = schema.allows_pause and (route == 'approval' or route == 'external_result')
  if
    not self.output_candidate_announced
    and (output or deferred or (schema.text and kind == 'text') or (schema.allows_image and kind == 'file'))
  then
    self.output_candidate_announced = true
    self.run:emit(
      'output_candidate_started',
      output and { tool_name = block.tool_name, tool_call_id = block.tool_call_id } or {}
    )
  end
  return index + 1
end

function Stream:apply_delta(delta, index)
  local blocks = self.response.blocks
  index = index or #blocks
  local block = blocks[index]
  if delta.arguments_delta then block.raw_arguments = block.raw_arguments .. delta.arguments_delta end
  if delta.content_delta then block.content = block.content .. delta.content_delta end
  if delta.signature_delta then block.signature = delta.signature_delta end
  if delta.provider_name then block.provider_name = delta.provider_name end
  self:_check_usage_limits()
  self.run:emit('block_updated', { index = index - 1, delta = delta })
end

function Stream:finish()
  local blocks = self.response.blocks
  local first = self.interleaved and 1 or #blocks
  for index = first, #blocks do
    local next_block = blocks[index + 1]
    self:close_block(index, next_block and next_block.block_kind)
  end
  return self.response
end

return Stream
