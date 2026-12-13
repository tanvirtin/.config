local replay = {}

local function extract_text(content)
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

local function build_chunk(kind, text)
  return { sessionUpdate = kind, content = { type = 'text', text = text } }
end

local function decode_raw_input(args)
  if type(args) ~= 'string' then return args end

  local ok, decoded = pcall(vim.json.decode, args)

  return ok and decoded or nil
end

local HANDLERS = {
  prompt = function(block)
    local text = extract_text(block.content)

    return text and build_chunk('user_message_chunk', text)
  end,
  text = function(block)
    return block.content ~= '' and build_chunk('agent_message_chunk', block.content) or nil
  end,
  thinking = function(block)
    return block.content ~= '' and build_chunk('agent_thought_chunk', block.content) or nil
  end,
  ['tool-call'] = function(block)
    return {
      sessionUpdate = 'tool_call',
      toolCallId = block.tool_call_id,
      title = block.tool_name,
      kind = 'other',
      status = 'in_progress',
      rawInput = decode_raw_input(block.args),
    }
  end,
  ['tool-return'] = function(block)
    local text = type(block.content) == 'string' and block.content or vim.json.encode(block.content)

    return {
      sessionUpdate = 'tool_call_update',
      toolCallId = block.tool_call_id,
      status = block.outcome == 'success' and 'completed' or 'failed',
      content = { { type = 'content', content = { type = 'text', text = text } } },
    }
  end,
}

function replay.build_updates(history)
  local updates = {}

  for _, message in ipairs(history or {}) do
    for _, block in ipairs(message.blocks or {}) do
      local handler = HANDLERS[block.block_kind]
      local update = handler and handler(block)

      if update then updates[#updates + 1] = update end
    end
  end

  return updates
end

return replay
