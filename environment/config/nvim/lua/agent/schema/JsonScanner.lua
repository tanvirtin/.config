local Object = require('core.Object')

---@class agent.schema.JsonScanner : core.Object
---@field text string
---@field pos integer
local JsonScanner = Object:extend()

local WHITESPACE = '[ \t\r\n]'

function JsonScanner:constructor(text)
  return { text = text, pos = 1 }
end

function JsonScanner._find_position(text, index)
  local line, last = 1, 0

  for found in text:sub(1, index):gmatch('()\n') do
    line = line + 1
    last = found
  end

  return { line = line, column = index - last }
end

function JsonScanner._fail(message, index)
  error({ syntax = message, index = index }, 0)
end

function JsonScanner:skip()
  local _, finish = self.text:find('^' .. WHITESPACE .. '*', self.pos)

  self.pos = finish + 1
end

function JsonScanner:fail_at_eof(message)
  JsonScanner._fail(message, math.max(#self.text, 1))
end

function JsonScanner:peek()
  return self.text:sub(self.pos, self.pos)
end

function JsonScanner:expect_literal(word)
  for offset = 1, #word do
    local char = self.text:sub(self.pos + offset - 1, self.pos + offset - 1)

    if char == '' then self:fail_at_eof('EOF while parsing a value') end

    if char ~= word:sub(offset, offset) then JsonScanner._fail('expected ident', self.pos + offset - 1) end
  end

  self.pos = self.pos + #word
end

function JsonScanner:parse_string()
  local index = self.pos + 1

  while true do
    local char = self.text:sub(index, index)

    if char == '' then self:fail_at_eof('EOF while parsing a string') end

    if char == '"' then
      self.pos = index + 1

      return
    end

    if char == '\\' then
      local escape = self.text:sub(index + 1, index + 1)

      if escape == '' then self:fail_at_eof('EOF while parsing a string') end

      if not escape:match('["\\/bfnrtu]') then JsonScanner._fail('invalid escape', index + 1) end

      index = index + 2
    elseif char:byte() < 32 then
      JsonScanner._fail('control character (\\u0000-\\u001F) found while parsing a string', index)
    else
      index = index + 1
    end
  end
end

function JsonScanner:parse_number()
  local _, finish = self.text:find('^-?%d+%.?%d*[eE]?[+-]?%d*', self.pos)

  if not finish then JsonScanner._fail('invalid number', self.pos) end

  self.pos = finish + 1
end

function JsonScanner:parse_sequence(close, label, item)
  self.pos = self.pos + 1
  self:skip()

  if self:peek() == '' then self:fail_at_eof('EOF while parsing ' .. label) end

  if self:peek() == close then
    self.pos = self.pos + 1

    return
  end

  while true do
    item(self)
    self:skip()

    local char = self:peek()

    if char == '' then self:fail_at_eof('EOF while parsing ' .. label) end

    if char == close then
      self.pos = self.pos + 1

      return
    end

    if char ~= ',' then JsonScanner._fail('expected `,` or `' .. close .. '`', self.pos) end

    self.pos = self.pos + 1
    self:skip()

    if self:peek() == close then JsonScanner._fail('trailing comma', self.pos) end

    if self:peek() == '' then self:fail_at_eof('EOF while parsing ' .. label) end
  end
end

function JsonScanner:parse_key()
  local char = self:peek()

  if char ~= '"' then JsonScanner._fail('key must be a string', self.pos) end

  self:parse_string()
  self:skip()

  char = self:peek()

  if char == '' then self:fail_at_eof('EOF while parsing an object') end

  if char ~= ':' then JsonScanner._fail('expected `:`', self.pos) end

  self.pos = self.pos + 1
end

function JsonScanner:parse_value()
  self:skip()

  local char = self:peek()

  if char == '' then self:fail_at_eof('EOF while parsing a value') end

  if char == '{' then
    self:parse_sequence('}', 'an object', function(scanner)
      scanner:parse_key()
      scanner:parse_value()
    end)
  elseif char == '[' then
    self:parse_sequence(']', 'a list', self.parse_value)
  elseif char == '"' then
    self:parse_string()
  elseif char == 't' then
    self:expect_literal('true')
  elseif char == 'f' then
    self:expect_literal('false')
  elseif char == 'n' then
    self:expect_literal('null')
  elseif char == '-' or char:match('%d') then
    self:parse_number()
  else
    JsonScanner._fail('expected value', self.pos)
  end
end

function JsonScanner:parse()
  self:parse_value()
  self:skip()
  if self.pos <= #self.text then JsonScanner._fail('trailing characters', self.pos) end
end

function JsonScanner.find_syntax_error(text)
  local scanner = JsonScanner(text)
  local ok, err = pcall(scanner.parse, scanner)
  if ok then return nil end
  if type(err) ~= 'table' or not err.syntax then error(err, 0) end

  local position = JsonScanner._find_position(text, err.index)
  return string.format('Invalid JSON: %s at line %d column %d', err.syntax, position.line, position.column)
end

return JsonScanner
