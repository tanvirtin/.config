local arguments = {}

local WHITESPACE = '[ \t\r\n]'

local function position(text, index)
  local line, last = 1, 0

  for found in text:sub(1, index):gmatch('()\n') do
    line = line + 1
    last = found
  end

  return line, index - last
end

local function fail(message, index)
  error({ syntax = message, index = index }, 0)
end

local Scanner = {}

Scanner.__index = Scanner

function Scanner:skip()
  local _, finish = self.text:find('^' .. WHITESPACE .. '*', self.pos)

  self.pos = finish + 1
end

function Scanner:eof(message)
  fail(message, math.max(#self.text, 1))
end

function Scanner:peek()
  return self.text:sub(self.pos, self.pos)
end

function Scanner:literal(word)
  for offset = 1, #word do
    local char = self.text:sub(self.pos + offset - 1, self.pos + offset - 1)

    if char == '' then self:eof('EOF while parsing a value') end

    if char ~= word:sub(offset, offset) then fail('expected ident', self.pos + offset - 1) end
  end

  self.pos = self.pos + #word
end

function Scanner:string()
  local index = self.pos + 1

  while true do
    local char = self.text:sub(index, index)

    if char == '' then self:eof('EOF while parsing a string') end

    if char == '"' then
      self.pos = index + 1

      return
    end

    if char == '\\' then
      local escape = self.text:sub(index + 1, index + 1)

      if escape == '' then self:eof('EOF while parsing a string') end

      if not escape:match('["\\/bfnrtu]') then fail('invalid escape', index + 1) end

      index = index + 2
    elseif char:byte() < 32 then
      fail('control character (\\u0000-\\u001F) found while parsing a string', index)
    else
      index = index + 1
    end
  end
end

function Scanner:number()
  local _, finish = self.text:find('^-?%d+%.?%d*[eE]?[+-]?%d*', self.pos)

  if not finish then fail('invalid number', self.pos) end

  self.pos = finish + 1
end

function Scanner:sequence(close, label, item)
  self.pos = self.pos + 1
  self:skip()

  if self:peek() == '' then self:eof('EOF while parsing ' .. label) end

  if self:peek() == close then
    self.pos = self.pos + 1

    return
  end

  while true do
    item(self)
    self:skip()

    local char = self:peek()

    if char == '' then self:eof('EOF while parsing ' .. label) end

    if char == close then
      self.pos = self.pos + 1

      return
    end

    if char ~= ',' then fail('expected `,` or `' .. close .. '`', self.pos) end

    self.pos = self.pos + 1
    self:skip()

    if self:peek() == close then fail('trailing comma', self.pos) end

    if self:peek() == '' then self:eof('EOF while parsing ' .. label) end
  end
end

function Scanner:member()
  local char = self:peek()

  if char ~= '"' then fail('key must be a string', self.pos) end

  self:string()
  self:skip()

  char = self:peek()

  if char == '' then self:eof('EOF while parsing an object') end

  if char ~= ':' then fail('expected `:`', self.pos) end

  self.pos = self.pos + 1
  self:value()
end

function Scanner:value()
  self:skip()

  local char = self:peek()

  if char == '' then self:eof('EOF while parsing a value') end

  if char == '{' then
    self:sequence('}', 'an object', self.member)
  elseif char == '[' then
    self:sequence(']', 'a list', self.value)
  elseif char == '"' then
    self:string()
  elseif char == 't' then
    self:literal('true')
  elseif char == 'f' then
    self:literal('false')
  elseif char == 'n' then
    self:literal('null')
  elseif char == '-' or char:match('%d') then
    self:number()
  else
    fail('expected value', self.pos)
  end
end

function arguments.syntax_error(text)
  local scanner = setmetatable({ text = text, pos = 1 }, Scanner)
  local ok, err = pcall(function()
    scanner:value()
    scanner:skip()

    if scanner.pos <= #text then fail('trailing characters', scanner.pos) end
  end)

  if ok then return nil end

  if type(err) ~= 'table' or not err.syntax then error(err, 0) end

  local line, column = position(text, err.index)

  return string.format('Invalid JSON: %s at line %d column %d', err.syntax, line, column)
end

function arguments.decode(raw)
  if type(raw) == 'table' then return raw, nil end

  local text = (raw == nil or raw == '') and '{}' or raw
  local message = arguments.syntax_error(text)

  if message then return nil, { type = 'json_invalid', loc = {}, msg = message, input = text } end

  local value = vim.json.decode(text)

  if type(value) ~= 'table' or value == vim.NIL or (value[1] ~= nil) then
    return nil, { type = 'dict_type', loc = {}, msg = 'Input should be a valid dictionary', input = value }
  end

  return value, nil
end

return arguments
