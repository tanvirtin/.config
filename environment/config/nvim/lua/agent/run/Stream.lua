local Usage = require('agent.Usage')
local Object = require('core.Object')
local ModelResponse = require('agent.messages.ModelResponse')

---@class agent.run.Stream : core.Object
---@field run agent.run.Run
---@field response agent.messages.ModelResponse
---@field announced boolean
---@field interleaved? boolean
local Stream = Object:extend()

function Stream:constructor(run)
  return {
    run = run,
    announced = false,
    response = ModelResponse({
      blocks = {},
      model_name = '',
      run_id = run.run_id,
      conversation_id = run.conversation_id,
    }, run.env),
  }
end

function Stream:_check()
  local usage = Usage(self.run.usage)
  usage:add_response(self.response.usage)
  self.run.limits:check_tokens(usage)
  self.run.limits:check_per_request_input_tokens(self.response.usage.input_tokens)
end

function Stream:_close(index, next_kind)
  local block = self.response.blocks[index]
  if not block then return end
  local kind = block.block_kind
  if kind == 'text' or kind == 'thinking' or kind == 'tool-call' or kind == 'native-tool-call' then
    self.run:emit('block_end', { index = index - 1, block = block, next_block_kind = next_kind })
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
  self:_check()
  if not interleaved then self:_close(index, kind) end
  self.run:emit(
    'block_start',
    { index = index, block = vim.deepcopy(block), previous_block_kind = previous and previous.block_kind }
  )
  local tool = kind == 'tool-call' and self.run.manager:get_tool_kind(block.tool_name)
  local deferred = schema.allows_deferred and (tool == 'unapproved' or tool == 'external')
  if
    not self.announced
    and (output or deferred or (schema.text and kind == 'text') or (schema.allows_image and kind == 'file'))
  then
    self.announced = true
    self.run:emit('final_result', output and { tool_name = block.tool_name, tool_call_id = block.tool_call_id } or {})
  end
  return index + 1
end

function Stream:apply_delta(delta, index)
  local blocks = self.response.blocks
  index = index or #blocks
  local block = blocks[index]
  if delta.args_delta then block.args = block.args .. delta.args_delta end
  if delta.content_delta then block.content = block.content .. delta.content_delta end
  if delta.signature_delta then block.signature = delta.signature_delta end
  if delta.provider_name then block.provider_name = delta.provider_name end
  self:_check()
  self.run:emit('block_delta', { index = index - 1, delta = delta })
end

function Stream:finish()
  local blocks = self.response.blocks
  local first = self.interleaved and 1 or #blocks
  for index = first, #blocks do
    local next_block = blocks[index + 1]
    self:_close(index, next_block and next_block.block_kind)
  end
  return self.response
end

return Stream
