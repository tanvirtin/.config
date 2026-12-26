local fs = require('core.system.fs')
local text_util = require('core.text')
local str = require('core.utils.str')
local list = require('core.utils.list')
local object = require('core.utils.object')
local json = require('core.utils.json')

local compact = {}

compact.BUDGET = 6000
compact.WIDTH = 160

local CHARS_PER_TOKEN = 4

function compact.path(path)
  if not path or path == '' then return '[No Name]' end

  return fs.display(path)
end

function compact.raw(text)
  return str.trim(tostring(text or ''):gsub('%s+', ' '))
end

function compact.line(text, width)
  width = width or compact.WIDTH

  local line = compact.raw(text)

  if text_util.get_char_count(line) > width then line = text_util.slice_chars(line, 0, width - 1) .. '─' end

  return line
end

function compact._format_more(hidden, files, next_offset)
  local where = files > 1 and string.format(' in %d files', files) or ''

  return string.format('─ %d more%s (offset=%d)', hidden, where, next_offset)
end

function compact.order(items)
  local groups, order = {}, {}

  for _, item in ipairs(items) do
    local key = item.path or '[No Name]'

    if not groups[key] then
      groups[key] = {}
      order[#order + 1] = key
    end

    groups[key][#groups[key] + 1] = item
  end

  local out = {}

  for _, key in ipairs(order) do
    table.sort(groups[key], function(a, b)
      return (a.line or 0) < (b.line or 0)
    end)
    list.extend(out, groups[key])
  end

  return { ordered = out, groups = groups }
end

function compact._push_line(out, size, line)
  out[#out + 1] = line
  return size + #line + 1
end

function compact.locations(items, opts)
  opts = opts or {}

  local budget = opts.budget or compact.BUDGET
  local offset = opts.offset or 0
  local ordering = compact.order(items)
  local ordered, groups = ordering.ordered, ordering.groups
  local total = #ordered
  local out, size, shown = {}, 0, 0
  local current, last_line
  local stopped_at

  if opts.title then size = compact._push_line(out, size, string.format('%s (%d)', opts.title, total)) end
  if total == 0 then size = compact._push_line(out, size, opts.empty or 'no results') end

  for i = offset + 1, total do
    local item = ordered[i]
    local key = item.path or '[No Name]'
    local where = item.line and tostring(item.line) or ''

    if item.col and item.col > 1 then where = where .. ':' .. item.col end

    local text = item.text and compact.line(item.text, opts.width) or ''
    local line = '  ' .. where .. (text ~= '' and (': ' .. text) or '')
    local header = key ~= current and string.format('%s (%d)', compact.path(key), #groups[key]) or nil
    local cost = #line + (header and #header + 1 or 0)

    if size + cost > budget and shown > 0 then
      stopped_at = i
      break
    end

    if header then
      size = compact._push_line(out, size, header)
      current, last_line = key, nil
    end

    if line ~= last_line then size = compact._push_line(out, size, line) end

    last_line = line
    shown = shown + 1
  end

  if stopped_at then
    local files = {}

    for i = stopped_at, total do
      files[ordered[i].path or '[No Name]'] = true
    end

    compact._push_line(out, size, compact._format_more(total - stopped_at + 1, object.size(files), stopped_at - 1))
  end

  return { text = table.concat(out, '\n'), stats = { shown = shown, total = total } }
end

function compact._format_excerpt_line(number, text, hit, width)
  text = (text or ''):gsub('%s+$', '')

  if text_util.get_char_count(text) > width then text = text_util.slice_chars(text, 0, width - 1) .. '─' end

  return string.format('  %d%s %s', number, hit and ':' or '-', text)
end

function compact.excerpts(items, opts)
  local budget = opts.budget or compact.BUDGET
  local width = opts.width or compact.WIDTH
  local offset = opts.offset or 0
  local ordering = compact.order(items)
  local ordered, groups = ordering.ordered, ordering.groups
  local total = #ordered
  local out, size, shown = {}, 0, 0
  local current, lines, hits, covered
  local stopped_at

  if total == 0 then return { text = opts.empty or 'no results', stats = { shown = 0, total = 0 } } end

  for i = offset + 1, total do
    local item = ordered[i]
    local key = item.path or '[No Name]'
    local chunk = {}

    if key ~= current then
      chunk[#chunk + 1] = string.format('%s (%d)', compact.path(key), #groups[key])
      lines, hits, covered = opts.lines_of(key) or {}, {}, 0

      for _, hit in ipairs(groups[key]) do
        hits[hit.line] = true
      end
    end

    local first = math.max(item.line - opts.context, covered + 1, 1)
    local last = math.max(math.min(item.line + opts.context, #lines), item.line)

    if #lines == 0 then first = item.line end

    if covered > 0 and first > covered + 1 then chunk[#chunk + 1] = '  ─' end

    for number = first, last do
      chunk[#chunk + 1] = compact._format_excerpt_line(number, lines[number] or item.text, hits[number], width)
    end

    local cost = #table.concat(chunk, '\n') + 1

    if size + cost > budget and shown > 0 then
      stopped_at = i
      break
    end

    list.extend(out, chunk)
    size = size + cost
    current, covered = key, math.max(covered, last)
    shown = shown + 1
  end

  if stopped_at then
    local files = {}

    for i = stopped_at, total do
      files[ordered[i].path or '[No Name]'] = true
    end

    out[#out + 1] = compact._format_more(total - stopped_at + 1, object.size(files), stopped_at - 1)
  end

  return { text = table.concat(out, '\n'), stats = { shown = shown, total = total } }
end

function compact.rows(rows, columns, opts)
  opts = opts or {}

  local budget = opts.budget or compact.BUDGET
  local offset = opts.offset or 0
  local out = { table.concat(columns, ' | ') }
  local size = #out[1]

  for i = offset + 1, #rows do
    local row = rows[i]
    local cells = {}

    for j, column in ipairs(columns) do
      local value = row[column]
      cells[j] = value == nil and '' or compact.line(value, opts.width)
    end

    local line = table.concat(cells, ' | ')

    if size + #line > budget then
      out[#out + 1] = string.format('─ %d more rows (offset=%d)', #rows - i + 1, i - 1)
      break
    end

    out[#out + 1] = line
    size = size + #line + 1
  end

  return table.concat(out, '\n')
end

function compact.text(text, budget)
  budget = budget or compact.BUDGET

  if #text <= budget then return text end

  local lines = str.split(text, '\n', { plain = true })
  local head, tail = {}, {}
  local size = 0
  local first, last = 1, #lines

  while first <= last and size < budget * 2 / 3 do
    head[#head + 1] = lines[first]
    size = size + #lines[first] + 1
    first = first + 1
  end

  while last >= first and size < budget do
    table.insert(tail, 1, lines[last])
    size = size + #lines[last] + 1
    last = last - 1
  end

  local omitted = last - first + 1

  if omitted <= 0 then return text:sub(1, budget) .. '─' end

  return table.concat(head, '\n') .. string.format('\n─ %d lines omitted ─\n', omitted) .. table.concat(tail, '\n')
end

local stats = {}

function compact.reply(caller, raw, text)
  local raw_size = type(raw) == 'string' and #raw or #json.encode(raw == nil and json.null or raw)
  local entry = stats[caller or ''] or { calls = 0, raw = 0, compact = 0 }

  entry.calls = entry.calls + 1
  entry.raw = entry.raw + raw_size
  entry.compact = entry.compact + #text
  stats[caller or ''] = entry

  return text
end

function compact.stats(caller)
  local calls, raw, out = 0, 0, 0

  for key, entry in pairs(stats) do
    if caller == nil or key == caller then
      calls = calls + entry.calls
      raw = raw + entry.raw
      out = out + entry.compact
    end
  end

  return {
    calls = calls,
    raw_tokens = math.ceil(raw / CHARS_PER_TOKEN),
    tokens = math.ceil(out / CHARS_PER_TOKEN),
    saved_tokens = math.max(0, math.ceil((raw - out) / CHARS_PER_TOKEN)),
  }
end

function compact.reset_stats()
  stats = {}
end

return compact
