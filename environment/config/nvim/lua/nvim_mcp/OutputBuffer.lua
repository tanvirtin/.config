local str = require('core.utils.str')
local Object = require('core.Object')

local OutputBuffer = Object:extend()

OutputBuffer.DEFAULT_LIMIT = 16384
OutputBuffer.DEFAULT_HEAD = 4096
OutputBuffer.DEFAULT_TAIL = 12288

function OutputBuffer:constructor(opts)
  opts = opts or {}
  local limit = opts.limit or OutputBuffer.DEFAULT_LIMIT
  local head_limit = opts.head_limit or math.min(OutputBuffer.DEFAULT_HEAD, limit)
  local tail_limit = opts.tail_limit or math.max(0, limit - head_limit)

  return {
    limit = limit,
    head_limit = head_limit,
    tail_limit = tail_limit,
    head_chunks = {},
    head_len = 0,
    tail = '',
    total = 0,
  }
end

function OutputBuffer._trim_utf8_prefix(text, limit)
  if #text <= limit then return text end
  local last = limit
  while last > 0 and text:byte(last + 1) >= 128 and text:byte(last + 1) < 192 do
    last = last - 1
  end
  return text:sub(1, last)
end

function OutputBuffer._trim_utf8_suffix(text, limit)
  if #text <= limit then return text end
  local first = #text - limit + 1
  while first <= #text and text:byte(first) >= 128 and text:byte(first) < 192 do
    first = first + 1
  end
  return text:sub(first)
end

function OutputBuffer:append(data)
  if type(data) ~= 'string' or data == '' then return self end

  self.total = self.total + #data

  if self.head_len < self.head_limit then
    local take = math.min(#data, self.head_limit - self.head_len)
    self.head_chunks[#self.head_chunks + 1] = data:sub(1, take)
    self.head_len = self.head_len + take
  end

  if self.total <= self.limit then
    self.tail = self.tail .. data
  else
    local combined = self.tail .. data
    self.tail = #combined > self.tail_limit and combined:sub(#combined - self.tail_limit + 1) or combined
  end

  return self
end

function OutputBuffer:build_writer()
  return function(err, data)
    if not err then self:append(data) end
  end
end

function OutputBuffer:finish()
  if self.total == 0 then return '(no output)' end
  if self.total <= self.limit then return str.clean_utf8(self.tail) end

  local head = str.clean_utf8(OutputBuffer._trim_utf8_prefix(table.concat(self.head_chunks), self.head_limit))
  local suffix = str.clean_utf8(OutputBuffer._trim_utf8_suffix(self.tail, self.tail_limit))
  local omitted = math.max(0, self.total - #head - #suffix)
  return string.format('%s\n\n[... %d bytes omitted ...]\n\n%s', head, omitted, suffix)
end

return OutputBuffer
