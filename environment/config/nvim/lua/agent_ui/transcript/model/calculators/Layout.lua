local fences = require('core.fences')
local Block = require('agent_ui.transcript.model.Block')

local Layout = {}

function Layout.block_at(list, row)
  local low, high = 1, #list

  while low <= high do
    local mid = math.floor((low + high) / 2)
    local block = list[mid]

    if row < block.start then
      high = mid - 1
    elseif row >= block.finish then
      low = mid + 1
    else
      return block
    end
  end

  return list[#list]
end

function Layout._has_same_lines(a, b)
  if #a ~= #b then return false end

  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end

  return true
end

function Layout.streaming(list, i)
  return i == #list and list[i].kind == Block.KIND.message
end

function Layout.first_changed(old, new)
  for i = 1, math.max(#old, #new) do
    local a, b = old[i], new[i]

    if not a or not b then return i end
    if a ~= b and (a.kind ~= b.kind or not Layout._has_same_lines(a.lines, b.lines)) then return i end
    if Layout.streaming(old, i) ~= Layout.streaming(new, i) then return i end
  end
end

function Layout.place(list, from, row)
  if Layout.streaming(list, from) then
    local block = list[from]
    block.start, block.finish = row, row + #block.lines
    return block.lines
  end

  local lines, n = {}, 0

  for i = from, #list do
    local block = list[i]

    block.start = row + n

    for _, line in ipairs(block.lines) do
      n = n + 1
      lines[n] = line
    end

    if not Layout.streaming(list, i) then
      n = n + 1
      lines[n] = ''
    end

    block.finish = row + n
  end

  return lines
end

function Layout._is_fenced(spans, index)
  for _, span in ipairs(spans) do
    if index > span[1] and index <= span[2] then return true end
  end

  return false
end

function Layout._strip_quotes(lines)
  local out = {}

  for i, line in ipairs(lines) do
    if line:sub(1, 1) ~= '>' then return lines end

    out[i] = line:gsub('^> ?', '')
  end

  return out
end

function Layout.settled(lines, limit, previous)
  local first = 1
  if
    previous
    and previous > 0
    and previous < limit
    and lines[1]
    and lines[1]:sub(1, 1) ~= '>'
    and lines[previous + 1]
    and not lines[previous + 1]:find('^[%s|]')
    and lines[previous + 1] ~= ''
  then
    first = previous + 1
  end
  lines = Layout._strip_quotes(lines)

  local parsed = fences.fences(lines, first)
  local spans, unclosed = parsed.spans, parsed.open

  if unclosed then spans[#spans + 1] = { unclosed[1], math.huge } end

  for j = math.min(limit, #lines), math.max(2, first), -1 do
    local line = lines[j]

    if lines[j - 1] == '' and line ~= '' and not line:find('^[%s|]') and not Layout._is_fenced(spans, j) then
      return j - 1
    end
  end

  return 0
end

function Layout.prompt_above(list, row)
  if #list == 0 or row <= 0 then return nil end

  local block = Layout.block_at(list, row)

  for i = block and block.index or 0, 1, -1 do
    local candidate = list[i]

    if candidate.kind == Block.KIND.prompt and not candidate.steered then
      return candidate.start < row and candidate or nil
    end
  end
end

function Layout.signature(block)
  return table.concat({
    block.kind,
    tostring(block.status),
    tostring(block.finished),
    tostring(block.live),
    tostring(block.added),
    tostring(block.removed),
    tostring(block.nested),
    tostring(block.first_child),
    tostring(block.last_child),
    tostring(block.tight),
    tostring(block.frame_top),
    tostring(block.frame_bottom),
    tostring(block.denied),
    tostring(block.interrupted),
    tostring(block.open_parent),
    tostring(block.sibling),
    tostring(block.siblings),
    tostring(block.digest),
    tostring(block.steered),
    tostring(block.steer_waiting),
    tostring(block.from),
    tostring(block.lead),
    tostring(block.selections),
    tostring(block.label),
    tostring(block.reason),
    tostring(block.duration),
    tostring(block.tools),
    tostring(block.files),
    tostring(block.grouped),
    tostring(block.attached),
    tostring(block.whole),
    block.statuses and table.concat(block.statuses, ',') or '',
    block.links and tostring(#block.links) or '',
  }, ':')
end

return Layout
