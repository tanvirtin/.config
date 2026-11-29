local Look = {}

Look.CONTRAST = 3
Look.HOLE_MAX = 3
Look.BLANK = { [' '] = true, [''] = true }

local function channel(value)
  value = value / 255

  if value <= 0.03928 then return value / 12.92 end

  return ((value + 0.055) / 1.055) ^ 2.4
end

local function luminance(hex)
  local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)

  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
end

function Look.decorative(char)
  return char:match('^\226[\148-\150]') ~= nil
end

function Look.family(group)
  return (group:gsub('(Breath%a*)%d+$', '%1'))
end

function Look.ratio(a, b)
  local la, lb = luminance(a), luminance(b)

  if la < lb then
    la, lb = lb, la
  end

  return (la + 0.05) / (lb + 0.05)
end

local function place(row, col, cell, why)
  return {
    row = row,
    col = col,
    char = cell.char,
    fg = cell.fg,
    bg = cell.bg,
    group = cell.group,
    groups = cell.groups or {},
    why = why,
  }
end

function Look.contrast(grid, minimum)
  minimum = minimum or Look.CONTRAST

  local found = {}

  for row, cells in ipairs(grid) do
    for col, cell in ipairs(cells) do
      if not Look.BLANK[cell.char] and not Look.decorative(cell.char) and cell.fg and cell.bg then
        local ratio = Look.ratio(cell.fg, cell.bg)

        if ratio < minimum then
          found[#found + 1] = place(row, col, cell, string.format('contrast %.2f below %.1f', ratio, minimum))
        end
      end
    end
  end

  return found
end

function Look.holes(grid)
  local found = {}

  for row, cells in ipairs(grid) do
    local col = 1

    while col <= #cells do
      local bg = cells[col].bg
      local stop = col

      while stop < #cells and cells[stop + 1].bg == bg do
        stop = stop + 1
      end

      local before, after = cells[col - 1], cells[stop + 1]
      local width = stop - col + 1

      if before and after and before.bg == after.bg and before.bg ~= bg and width <= Look.HOLE_MAX then
        found[#found + 1] = place(
          row,
          col,
          cells[col],
          string.format('a %d-cell patch of %s inside %s', width, tostring(bg), tostring(before.bg))
        )
      end

      col = stop + 1
    end
  end

  return found
end

local function band(cells, default)
  local bg = cells[1] and cells[1].bg

  if not bg or bg == default then return nil end

  local stop = 1

  while stop < #cells and cells[stop + 1].bg == bg do
    stop = stop + 1
  end

  return { bg = bg, stop = stop }
end

function Look.ragged(grid, default)
  local found = {}
  local first = 1

  while first <= #grid do
    local head = band(grid[first], default)
    local last = first

    if head then
      while grid[last + 1] and band(grid[last + 1], default) and band(grid[last + 1], default).bg == head.bg do
        last = last + 1
      end

      local counts, best = {}, nil

      for row = first, last do
        local stop = band(grid[row], default).stop

        counts[stop] = (counts[stop] or 0) + 1

        if not best or counts[stop] > counts[best] then best = stop end
      end

      for row = first, last do
        local stop = band(grid[row], default).stop

        if stop ~= best then
          found[#found + 1] =
            place(row, stop, grid[row][stop], string.format('band ends at column %d, its rows end at %d', stop, best))
        end
      end
    end

    first = last + 1
  end

  return found
end

Look.THIRD_PARTY = { '^lualine', '^[Bb]ufferline', '^BufferLine', 'DevIcon', '^Snacks', '^Neotree' }

local function foreign(item, patterns)
  for _, group in ipairs(item.groups) do
    for _, pattern in ipairs(patterns) do
      if group:find(pattern) then return true end
    end
  end

  return false
end

function Look.audit(grid, opts)
  opts = opts or {}

  local found = {}

  for _, rule in ipairs({ 'contrast', 'holes', 'ragged' }) do
    if not (opts.skip or {})[rule] then
      for _, item in ipairs(Look[rule](grid, rule == 'ragged' and opts.default or opts.contrast)) do
        item.rule = rule

        local families = {}

        for index, group in ipairs(item.groups) do
          families[index] = Look.family(group)
        end

        item.signature = rule .. ':' .. table.concat(families, '+')

        if not foreign(item, opts.ignore or Look.THIRD_PARTY) then found[#found + 1] = item end
      end
    end
  end

  return found
end

function Look.report(found, limit)
  local lines = {}

  for index, item in ipairs(found) do
    if index > (limit or 12) then
      lines[#lines + 1] = string.format('... and %d more', #found - index + 1)
      break
    end

    lines[#lines + 1] = string.format(
      '%s %d:%d %q [%s] fg=%s bg=%s %s',
      item.rule,
      item.row,
      item.col,
      item.char,
      tostring(item.group),
      tostring(item.fg),
      tostring(item.bg),
      item.why
    )
  end

  return table.concat(lines, '\n')
end

return Look
