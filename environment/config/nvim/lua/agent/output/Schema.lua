local Object = require('core.Object')
local feedback = require('agent.run.feedback')

local DEFAULT_NAME = 'final_result'

---@class agent.output.Schema : core.Object
---@field text? table
---@field tools table<string, table>
---@field order string[]
---@field allows_none boolean
---@field allows_image boolean
---@field allows_pause boolean
local Schema = Object:extend()

function Schema:_make_unique_tool_name(name, taken)
  local candidate, index = name, 1

  while taken[candidate] do
    index = index + 1
    candidate = name .. '_' .. index
  end

  return candidate
end

function Schema:constructor(spec)
  local entries = {}

  for _, entry in ipairs(spec.tools or {}) do
    entries[#entries + 1] = entry
  end

  if spec.allows_none and #entries > 0 then entries[#entries + 1] = { processor = spec.none } end

  local tools, order = {}, {}
  local multiple = #entries > 1

  for _, entry in ipairs(entries) do
    local base = entry.name
      or (DEFAULT_NAME .. (multiple and ('_' .. (entry.processor.display_name:gsub('[^%w_]', ''))) or ''))
    local name = self:_make_unique_tool_name(base, tools)

    tools[name] = { name = name, processor = entry.processor }
    order[#order + 1] = name
  end

  return {
    text = spec.text,
    tools = tools,
    order = order,
    allows_none = spec.allows_none == true,
    allows_image = spec.allows_image == true,
    allows_pause = spec.allows_pause == true,
  }
end

function Schema:has_tools()
  return #self.order > 0
end

function Schema:is_structured_text()
  return self.text ~= nil and self.text.validate ~= nil
end

function Schema:collect_alternatives(has_function_tools, found_image)
  local out = {}

  if self:has_tools() then
    out[#out + 1] = 'include your response in a tool call'
  elseif has_function_tools then
    out[#out + 1] = 'call a tool'
  end

  if self.allows_image and not found_image then out[#out + 1] = 'return an image' end

  if self.text then table.insert(out, 1, 'return text') end

  return out
end

function Schema:describe_missing_output(has_function_tools)
  return feedback.describe_missing_output(self:collect_alternatives(has_function_tools, false))
end

return Schema
