local str = require('core.utils.str')
local errors = require('agent.errors')
local tokens = require('agent.tokens')
local types = require('agent.schema.types')
local Object = require('core.Object')
local object = require('core.utils.object')
local render = require('agent.messages.render')
local TextBlock = require('agent.messages.TextBlock')
local FileBlock = require('agent.messages.FileBlock')
local RequestUsage = require('agent.messages.RequestUsage')
local ModelResponse = require('agent.messages.ModelResponse')
local ThinkingBlock = require('agent.messages.ThinkingBlock')
local ToolCallBlock = require('agent.messages.ToolCallBlock')
local BinaryContent = require('agent.messages.content').BinaryContent
local NativeToolCallBlock = require('agent.messages.NativeToolCallBlock')
local NativeToolReturnBlock = require('agent.messages.NativeToolReturnBlock')

---@class agent.models.FakeModel : core.Object
---@field turns table[]
---@field script table
---@field leader boolean
---@field env table
local FakeModel = Object:extend()

function FakeModel:constructor(options)
  return {
    model_route = options.model_route or options.name,
    turns = options.turns,
    script = options.script,
    leader = options.leader == true,
    env = options.env,
  }
end

function FakeModel:get_model_route()
  return self.model_route or self.name
end

function FakeModel:get_model_name()
  return self:get_model_route()
end

function FakeModel:get_provider_name()
  return nil
end

function FakeModel:is_local()
  return false
end

function FakeModel:get_context_window()
  return nil
end

function FakeModel:get_endpoint_key()
  return nil
end

function FakeModel:begin()
  if self.leader then self.script.requests = self.script.requests + 1 end
end

function FakeModel:_get_turn()
  return self.turns[math.min(self.script.requests, #self.turns)]
end

function FakeModel:_build_block(spec)
  local env = self.env

  if spec.text ~= nil then return TextBlock({ content = spec.text }, env) end

  if spec.thinking ~= nil then return ThinkingBlock({ content = spec.thinking, signature = spec.signature }, env) end

  if spec.tool_call then
    local call = spec.tool_call
    local args = call.args

    if type(args) ~= 'string' then args = render.format_json(args or {}) end

    return ToolCallBlock({ tool_name = call.name, raw_arguments = args, tool_call_id = call.id }, env)
  end

  if spec.native_call then
    local call = spec.native_call
    local args = call.args

    if type(args) ~= 'string' then args = render.format_json(args or {}) end

    return NativeToolCallBlock({ tool_name = call.name, raw_arguments = args, tool_call_id = call.id }, env)
  end

  if spec.native_return then
    local ret = spec.native_return

    return NativeToolReturnBlock({ tool_name = ret.name, content = ret.content, tool_call_id = ret.id }, env)
  end

  if spec.image then
    local data = str.decode_base64(spec.image.data)

    return FileBlock({ content = BinaryContent({ data = data, media_type = spec.image.media_type }, env) }, env)
  end

  error('unknown block spec ' .. object.inspect(spec))
end

function FakeModel._split_pieces(text, spec)
  local out, cuts = {}, {}
  if type(spec) == 'table' then
    for _, cut in ipairs(spec.split or {}) do
      cuts[cut] = true
    end
  end
  local index, start = 0, 1
  for pos in text:gmatch('()[%z\1-\127\194-\244][\128-\191]*') do
    if index > 0 and (spec == 'per_char' or cuts[index]) then
      out[#out + 1] = text:sub(start, pos - 1)
      start = pos
    end
    index = index + 1
  end
  out[#out + 1] = text:sub(start)
  return out
end

function FakeModel._split_fragments(block, spec)
  local kind = block.block_kind
  if kind == 'tool-call' then return FakeModel._split_pieces(block.raw_arguments, spec) end
  if kind == 'thinking' or kind == 'text' then return FakeModel._split_pieces(block.content, spec) end
  if kind == 'native-tool-call' then return { block.raw_arguments } end
  return { tokens.format_value(block.content) }
end

function FakeModel._stream_chunk(stream, block, piece, first, signature)
  local kind = block.block_kind
  local provider = signature and 'function' or nil
  if first then
    if kind == 'tool-call' then block.raw_arguments = piece end
    if kind == 'text' or kind == 'thinking' then block.content = piece end
    if kind == 'thinking' then
      block.signature, block.provider_name = signature, provider
    end
    stream:start(block)
  elseif kind == 'tool-call' then
    stream:apply_delta({ block_delta_kind = 'tool-call', arguments_delta = piece, tool_call_id = block.tool_call_id })
  else
    stream:apply_delta({
      block_delta_kind = kind,
      content_delta = piece,
      signature_delta = signature,
      provider_name = provider,
    })
  end
end

function FakeModel:_stream(turn, stream)
  local response = stream.response
  local count = 0
  local function interrupt()
    error(errors.build_provider_error(turn.error or { kind = 'http', status = 500 }, self:get_model_name()), 0)
  end
  if turn.raise_after_chunk == 0 then interrupt() end
  response.model_name = self:get_model_name()
  response.usage = tokens.estimate({}, response)
  for _, spec in ipairs(turn.blocks or {}) do
    local block = self:_build_block(spec)
    local parts = FakeModel._split_fragments(block, turn.stream)
    if spec.text ~= '' then
      for i, piece in ipairs(parts) do
        response.usage.output_tokens = response.usage.output_tokens + tokens.count_text(piece)
        FakeModel._stream_chunk(stream, block, piece, i == 1, i == #parts and spec.signature or nil)
        count = count + 1
        if count == turn.raise_after_chunk then interrupt() end
      end
    end
  end
  if turn.raise_after_chunk then interrupt() end
  return response
end

function FakeModel:request(history, settings, options)
  local turn = self:_get_turn()

  if turn.raise then error(errors.build_provider_error(turn.raise, self:get_model_name()), 0) end

  if options and options.stream then return self:_stream(turn, options.stream) end

  local blocks = {}

  for index, spec in ipairs(turn.blocks or {}) do
    blocks[index] = self:_build_block(spec)
  end

  local response = ModelResponse({
    blocks = blocks,
    model_name = self:get_model_name(),
    timestamp = types.now(self.env),
    finish_reason = turn.finish_reason,
  }, self.env)

  local explicit = turn.usage

  if explicit and ((explicit.input or 0) ~= 0 or (explicit.output or 0) ~= 0) then
    response.usage =
      RequestUsage({ input_tokens = explicit.input or 0, output_tokens = explicit.output or 0 }, self.env)
  else
    response.usage = tokens.estimate(history, response)
  end

  return response
end

return FakeModel
