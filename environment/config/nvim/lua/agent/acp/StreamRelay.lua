local Object = require('core.Object')
local TextBatch = require('core.TextBatch')

local StreamRelay = Object:extend()

function StreamRelay:constructor(encoder, emit)
  local instance = {
    encoder = encoder,
    emit = emit,
    blocks = {},
    next_block = 0,
    chunk_kind = nil,
  }
  instance.text = TextBatch(function(chunk)
    emit(encoder:build_text_chunk(instance.chunk_kind, chunk), true)
  end)

  return instance
end

function StreamRelay:reset()
  self.blocks = {}
  self.next_block = 0
end

function StreamRelay:flush()
  self.text:flush()
end

function StreamRelay:close()
  self.text:close()
end

function StreamRelay:_drain()
  while self.blocks[self.next_block] do
    local entry = self.blocks[self.next_block]
    local update = entry.update

    if entry.parts then
      if #entry.parts > 0 then
        local text = table.concat(entry.parts)
        entry.parts = {}
        if self.chunk_kind ~= entry.chunk_kind then
          self.text:flush()
          self.chunk_kind = entry.chunk_kind
        end
        self.text:push(text)
      end
    elseif update and entry.complete then
      self.text:flush()
      self.emit(update, false)
    end

    if not entry.complete then return end

    self.blocks[self.next_block] = nil
    self.next_block = self.next_block + 1
  end
end

function StreamRelay:handle(event)
  if event.index == nil then return end

  local index = event.index
  local kind = event.event_kind
  if kind == 'block_started' then
    local block = event.block
    local block_kind = block.block_kind
    local chunk_kind = self.encoder:get_text_chunk_kind(block_kind)
    self.blocks[index] = {
      chunk_kind = chunk_kind,
      parts = chunk_kind and (block.content ~= '' and { block.content } or {}) or nil,
      complete = not chunk_kind and block_kind ~= 'tool-call',
    }
  elseif self.blocks[index] then
    local entry = self.blocks[index]
    if kind == 'block_ended' then
      if not entry.parts then entry.update = self.encoder:encode_block(event.block) end
      entry.complete = true
    elseif kind == 'block_updated' and entry.parts and event.delta.content_delta then
      entry.parts[#entry.parts + 1] = event.delta.content_delta
    end
  end

  self:_drain()
end

return StreamRelay
