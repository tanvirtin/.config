local object = require('core.utils.object')
local tokens = require('agent.tokens')
local ModelRequest = require('agent.messages.ModelRequest')
local CompactionBlock = require('agent.messages.CompactionBlock')
local SystemPromptBlock = require('agent.messages.SystemPromptBlock')

local compaction = {}

compaction.COMPACT_RATIO = 0.75
compaction.LOCAL_CONTEXT_CAP = 65536
compaction.KEEP_TOOL_ROUNDS = 6
compaction.PRUNE_MIN_BYTES = 1024

function compaction._estimate_text_tokens(text)
  if type(text) ~= 'string' or text == '' then return 0 end

  return math.max(tokens.count_text(text), math.ceil(#text / 4))
end

function compaction._estimate_prompt_tokens(content)
  if type(content) == 'string' then return compaction._estimate_text_tokens(content) end
  if type(content) ~= 'table' then return 0 end

  local total = 0
  for _, item in ipairs(content) do
    if type(item) == 'string' then
      total = total + compaction._estimate_text_tokens(item)
    elseif type(item) == 'table' and type(item.content) == 'string' then
      total = total + compaction._estimate_text_tokens(item.content)
    end
  end

  return total
end

function compaction._estimate_block_tokens(block, replay_reasoning)
  local kind = block.block_kind

  if kind == 'thinking' then return replay_reasoning and compaction._estimate_text_tokens(block.content) or 0 end
  if kind == 'prompt' then return compaction._estimate_prompt_tokens(block.content) end
  if kind == 'system-prompt' or kind == 'text' or kind == 'compaction' then
    return compaction._estimate_text_tokens(block.content)
  end
  if kind == 'retry-feedback' then
    local text = type(block.content) == 'string' and block.content or tokens.format_value(block.content)
    return compaction._estimate_text_tokens(text)
  end
  if kind == 'tool-return' or kind == 'native-tool-return' then
    return compaction._estimate_text_tokens(tokens.return_text(block))
  end
  if kind == 'tool-call' or kind == 'native-tool-call' then
    return 1 + compaction._estimate_text_tokens(tokens.format_args(block.raw_arguments))
  end
  if kind == 'file' then
    return type(block.content) == 'table' and type(block.content.data) == 'string' and #block.content.data or 0
  end

  return 0
end

function compaction._estimate_message_tokens(message, replay_reasoning)
  local total = 0

  for _, block in ipairs(message and message.blocks or {}) do
    total = total + compaction._estimate_block_tokens(block, replay_reasoning)
  end

  return total
end

function compaction._estimate_history_tokens(history, system, replay_reasoning)
  local overhead = tokens.estimate({}, { blocks = {} }).input_tokens
  local total = overhead + compaction._estimate_text_tokens(system)

  for _, message in ipairs(history or {}) do
    total = total + compaction._estimate_message_tokens(message, replay_reasoning)
  end

  return total
end

function compaction._has_tool_return(message)
  if not message or message.kind ~= 'request' then return false end

  for _, block in ipairs(message.blocks or {}) do
    if block.block_kind == 'tool-return' then return true end
  end

  return false
end

function compaction._prune_message_returns(message)
  local changed = false
  local blocks = {}

  for index, block in ipairs(message.blocks or {}) do
    if block.block_kind == 'tool-return' then
      local raw = tokens.return_text(block)
      if #raw > compaction.PRUNE_MIN_BYTES then
        local stub = object.deep_copy(block)
        stub.content =
          string.format('[Earlier %s output omitted (%d bytes). Re-run if needed.]', block.tool_name or 'tool', #raw)
        blocks[index] = stub
        changed = true
      else
        blocks[index] = block
      end
    else
      blocks[index] = block
    end
  end

  if not changed then return message, false end

  local copy = object.extend({}, message, { blocks = blocks })
  return copy, true
end

function compaction._prune_tool_outputs(history)
  local tool_indices = {}

  for index, message in ipairs(history or {}) do
    if compaction._has_tool_return(message) then tool_indices[#tool_indices + 1] = index end
  end

  if #tool_indices <= compaction.KEEP_TOOL_ROUNDS then return history, false end

  local cutoff = tool_indices[#tool_indices - compaction.KEEP_TOOL_ROUNDS]
  local out, changed = {}, false

  for index, message in ipairs(history) do
    if index <= cutoff and compaction._has_tool_return(message) then
      local pruned, did_prune = compaction._prune_message_returns(message)
      out[index] = pruned
      changed = changed or did_prune
    else
      out[index] = message
    end
  end

  return changed and out or history, changed
end

function compaction.build_history(history, system, context_window, opts)
  opts = opts or {}
  local replay_reasoning = opts.replay_reasoning == true
  local effective_window = opts.is_local and math.min(context_window, compaction.LOCAL_CONTEXT_CAP) or context_window
  local limit = effective_window * compaction.COMPACT_RATIO

  if compaction._estimate_history_tokens(history, system, replay_reasoning) <= limit then return history end

  local candidate, pruned = compaction._prune_tool_outputs(history)
  if pruned and compaction._estimate_history_tokens(candidate, system, replay_reasoning) <= limit then
    return candidate
  end

  local overhead = tokens.estimate({}, { blocks = {} }).input_tokens
  local used = overhead + compaction._estimate_text_tokens(system)
  local first, round

  for i = #candidate, 1, -1 do
    local message = candidate[i]
    used = used + compaction._estimate_message_tokens(message, replay_reasoning)
    if used > limit and (first or round) then break end
    if message.kind == 'response' and candidate[i + 1] and candidate[i + 1].kind == 'request' then
      round = i
    elseif message.kind == 'request' then
      local block = message.blocks[1]
      if block and block.block_kind == 'prompt' then first = i end
    end
  end

  first = first or round
  if used <= limit or not first or first == 1 then return candidate end

  local blocks = {}
  if system then blocks[1] = SystemPromptBlock({ content = system }) end
  blocks[#blocks + 1] =
    CompactionBlock({ content = string.format('Earlier history omitted (%d messages).', first - 1) })

  if first == round then
    for i = first - 1, 1, -1 do
      local found = false
      for _, block in ipairs(candidate[i].blocks) do
        if block.block_kind == 'prompt' then
          blocks[#blocks + 1] = block
          found = true
        end
      end
      if found then break end
    end
  end

  local compact = { ModelRequest({ blocks = blocks }) }
  for i = first, #candidate do
    compact[#compact + 1] = candidate[i]
  end

  return compact
end

function compaction.wrap_model(model, system_prompt, context_window)
  if not context_window and not system_prompt then return model end

  local is_local = type(model) == 'table' and type(model.is_local) == 'function' and model:is_local() == true
  local replay_reasoning = type(model) == 'table'
    and type(model.protocol) == 'table'
    and model.protocol.replay_reasoning == true

  return setmetatable({
    begin = function()
      return model:begin()
    end,
    request = function(_, history, ...)
      local view = context_window
          and compaction.build_history(history, system_prompt, context_window, {
            is_local = is_local,
            replay_reasoning = replay_reasoning,
          })
        or history
      local head = view[1]
      if system_prompt and head and head.kind == 'request' then
        local block = head.blocks[1]
        if not block or block.block_kind ~= 'system-prompt' or block.content ~= system_prompt then
          if view == history then
            local copied = {}
            for i = 1, #history do
              copied[i] = history[i]
            end
            view = copied
          end
          local request = object.deep_copy(head)
          if block and block.block_kind == 'system-prompt' then table.remove(request.blocks, 1) end
          table.insert(request.blocks, 1, SystemPromptBlock({ content = system_prompt }))
          view[1] = request
        end
      end
      return model:request(view, ...)
    end,
  }, { __index = model })
end

return compaction
