local object = require('core.utils.object')
local tokens = require('agent.tokens')
local ModelRequest = require('agent.messages.ModelRequest')
local CompactionBlock = require('agent.messages.CompactionBlock')
local SystemPromptBlock = require('agent.messages.SystemPromptBlock')

local compaction = {}

function compaction.build_history(history, system, context_window)
  local limit = context_window * 0.8
  local empty = { blocks = {} }
  local overhead = tokens.estimate({}, empty).input_tokens
  local used = overhead + tokens.count_text(system)
  local first, round

  for i = #history, 1, -1 do
    local message = history[i]
    local usage = tokens.estimate({ message }, empty)
    used = used + usage.input_tokens + usage.output_tokens - overhead
    if used > limit and (first or round) then break end
    if message.kind == 'response' and history[i + 1] and history[i + 1].kind == 'request' then
      round = i
    elseif message.kind == 'request' then
      local block = message.blocks[1]
      if block and block.block_kind == 'prompt' then first = i end
    end
  end

  first = first or round
  if used <= limit or not first or first == 1 then return history end

  local blocks = {}
  if system then blocks[1] = SystemPromptBlock({ content = system }) end
  blocks[#blocks + 1] =
    CompactionBlock({ content = string.format('Earlier history omitted (%d messages).', first - 1) })

  if first == round then
    for i = first - 1, 1, -1 do
      local found = false
      for _, block in ipairs(history[i].blocks) do
        if block.block_kind == 'prompt' then
          blocks[#blocks + 1] = block
          found = true
        end
      end
      if found then break end
    end
  end

  local compact = { ModelRequest({ blocks = blocks }) }
  for i = first, #history do
    compact[#compact + 1] = history[i]
  end

  return compact
end

function compaction.wrap_model(model, system_prompt, context_window)
  if not context_window and not system_prompt then return model end

  return setmetatable({
    begin = function()
      return model:begin()
    end,
    request = function(_, history, ...)
      local view = context_window and compaction.build_history(history, system_prompt, context_window) or history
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
