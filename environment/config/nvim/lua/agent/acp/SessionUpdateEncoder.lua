local json = require('core.utils.json')
local render = require('agent.messages.render')
local Object = require('core.Object')

---@class agent.acp.SessionUpdateEncoder : core.Object
---@field tool_call_visibilities table<string, string>
local SessionUpdateEncoder = Object:extend()
local TEXT_CHUNK_KINDS = { text = 'agent_message_chunk', thinking = 'agent_thought_chunk' }

function SessionUpdateEncoder:constructor(tools)
  return { tools = tools or {}, tool_call_visibilities = {} }
end

function SessionUpdateEncoder:get_text_chunk_kind(block_kind)
  return TEXT_CHUNK_KINDS[block_kind]
end

function SessionUpdateEncoder:build_text_chunk(kind, text)
  return { sessionUpdate = kind, content = { type = 'text', text = text } }
end

function SessionUpdateEncoder:_extract_prompt_text(content)
  if type(content) == 'string' then return content end

  if type(content) ~= 'table' then return nil end

  local parts = {}

  for _, item in ipairs(content) do
    if type(item) == 'string' then
      parts[#parts + 1] = item
    elseif type(item) == 'table' and type(item.content) == 'string' then
      parts[#parts + 1] = item.content
    end
  end

  return #parts > 0 and table.concat(parts, '\n') or nil
end

function SessionUpdateEncoder:_decode_tool_arguments(args)
  if type(args) ~= 'string' then return args end

  local ok, decoded = pcall(json.decode, args)

  return ok and decoded or nil
end

function SessionUpdateEncoder:_encode_prompt(block)
  local text = self:_extract_prompt_text(block.content)

  return text and self:build_text_chunk('user_message_chunk', text)
end

function SessionUpdateEncoder:_encode_response_text(block)
  if block.content == '' then return nil end

  return self:build_text_chunk(self:get_text_chunk_kind(block.block_kind), block.content)
end

function SessionUpdateEncoder.describe_tool(tool, request)
  local risk = tool.risk
  request.kind = tool.kind or (risk == 'read' and 'read' or risk == 'write' and 'edit' or 'execute')
  local input = request.rawInput
  if type(input) == 'table' and type(input.path) == 'string' then request.locations = { { path = input.path } } end
  return request
end

function SessionUpdateEncoder:_encode_tool_call(block)
  if block.tool_call_id then self.tool_call_visibilities[block.tool_call_id] = block.ui_visibility end

  if block.ui_visibility == 'private' then return nil end

  return self.describe_tool(self.tools[block.tool_name] or {}, {
    sessionUpdate = 'tool_call',
    toolCallId = block.tool_call_id,
    title = block.tool_name,
    status = 'in_progress',
    rawInput = block.ui_visibility ~= 'redacted' and self:_decode_tool_arguments(block.raw_arguments) or nil,
  })
end

function SessionUpdateEncoder:_encode_tool_return(block)
  local call_visibility = block.tool_call_id and self.tool_call_visibilities[block.tool_call_id]

  if block.ui_visibility == 'private' or call_visibility == 'private' then return nil end

  local text
  if block.ui_visibility ~= 'redacted' and call_visibility ~= 'redacted' then
    text = type(block.content) == 'string' and block.content or render.format_json(block.content)
  end

  return {
    sessionUpdate = 'tool_call_update',
    toolCallId = block.tool_call_id,
    status = block.outcome == 'success' and 'completed' or 'failed',
    content = text and { { type = 'content', content = { type = 'text', text = text } } } or nil,
  }
end

function SessionUpdateEncoder:encode_block(block)
  local kind = block.block_kind

  if kind == 'prompt' then return self:_encode_prompt(block) end

  if kind == 'text' or kind == 'thinking' then return self:_encode_response_text(block) end

  if kind == 'tool-call' then return self:_encode_tool_call(block) end

  if kind == 'tool-return' then return self:_encode_tool_return(block) end

  return nil
end

function SessionUpdateEncoder:encode_history(history)
  local updates = {}

  for _, message in ipairs(history or {}) do
    for _, block in ipairs(message.blocks or {}) do
      local update = self:encode_block(block)

      if update then updates[#updates + 1] = update end
    end
  end

  return updates
end

return SessionUpdateEncoder
