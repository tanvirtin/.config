local text = {}

local diff = (vim.text and vim.text.diff) or vim.diff

local function joined(lines)
  return #lines == 0 and '' or table.concat(lines, '\n') .. '\n'
end

function text.hunks(old, new)
  return diff(joined(old), joined(new), { result_type = 'indices' }) or {}
end

function text.changed_rows(old, new)
  local rows = {}

  for _, hunk in ipairs(text.hunks(old, new)) do
    local start, length = hunk[3], hunk[4]
    local first = math.max(start - 1, 0)
    local last = length > 0 and start + length - 2 or first

    for row = first, math.min(last, #new - 1) do
      rows[#rows + 1] = row
    end
  end

  return rows
end

function text.plural(n, word, many)
  return string.format('%d %s', n, n == 1 and word or (many or word .. 's'))
end

function text.width(value)
  return vim.fn.strdisplaywidth(value)
end

function text.get_char_count(value)
  return vim.fn.strchars(value)
end

function text.slice_chars(value, start, length)
  return vim.fn.strcharpart(value, start, length)
end

function text.width_of(chunks)
  local width = 0

  for _, chunk in ipairs(chunks) do
    width = width + text.width(chunk[1])
  end

  return width
end

function text.ago(ms)
  local seconds = math.floor(ms / 1000)

  if seconds < 5 then return 'just now' end
  if seconds < 60 then return seconds .. 's ago' end
  if seconds < 3600 then return math.floor(seconds / 60) .. 'm ago' end
  if seconds < 86400 then return math.floor(seconds / 3600) .. 'h ago' end

  return math.floor(seconds / 86400) .. 'd ago'
end

function text.chars(value)
  return vim.fn.split(value, '\\zs')
end

function text._wrap_tail_ascii(value, limit, count)
  local rows, from = {}, #value

  while #rows < count do
    while from > 0 and value:byte(from) == 32 do
      from = from - 1
    end

    if from == 0 then break end

    local start = math.max(0, from - limit)

    if start > 0 and value:byte(start) ~= 32 then
      local space = start + 1

      while space < from and value:byte(space) ~= 32 do
        space = space + 1
      end

      if space < from then start = space end
    end

    while start < from and value:byte(start + 1) == 32 do
      start = start + 1
    end

    table.insert(rows, 1, value:sub(start + 1, from))
    from = start
  end

  return rows
end

function text.wrap_tail(value, width, count)
  local limit = math.max(width, 1)

  if not value:find('[^ -~]') then return text._wrap_tail_ascii(value, limit, count) end

  local chars = vim.fn.split(value, '\\zs')
  local rows, from = {}, #chars

  while #rows < count do
    while from > 0 and chars[from] == ' ' do
      from = from - 1
    end

    if from == 0 then break end

    local start, used = from, 0

    while start > 0 do
      local step = text.width(chars[start])

      if used > 0 and used + step > limit then break end

      used, start = used + step, start - 1
    end

    if start > 0 and chars[start] ~= ' ' then
      local space = start + 1

      while space < from and chars[space] ~= ' ' do
        space = space + 1
      end

      if space < from then start = space end
    end

    while start < from and chars[start + 1] == ' ' do
      start = start + 1
    end

    table.insert(rows, 1, table.concat(chars, '', start + 1, from))
    from = start
  end

  return rows
end

function text.clip_bytes(value, limit)
  if #value <= limit then return value end
  if limit <= 3 then return string.rep('.', math.max(0, limit)) end

  local cut = limit - 3

  while cut > 0 and value:byte(cut + 1) >= 0x80 and value:byte(cut + 1) < 0xC0 do
    cut = cut - 1
  end

  return value:sub(1, cut) .. '...'
end

function text.truncate(value, width)
  if width <= 0 then return '' end
  if text.width(value) <= width then return value end

  for n = vim.fn.strchars(value) - 1, 0, -1 do
    local cut = vim.fn.strcharpart(value, 0, n) .. '─'

    if text.width(cut) <= width then return cut end
  end

  return ''
end

function text.fuzzy(items, query, key)
  return vim.fn.matchfuzzy(items, query, { text_cb = key })
end

function text.read_file(path)
  return vim.fn.readfile(path)
end

function text.display_path(path)
  return vim.fn.fnamemodify(path, ':~:.')
end

return text
