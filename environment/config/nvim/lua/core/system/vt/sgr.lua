local sgr = {}

local FLAGS = { [1] = 'bold', [2] = 'faint', [3] = 'italic', [4] = 'underline', [7] = 'inverse', [9] = 'strike' }

local CLEARS = {
  [22] = { 'bold', 'faint' },
  [23] = { 'italic' },
  [24] = { 'underline' },
  [27] = { 'inverse' },
  [29] = { 'strike' },
  [39] = { 'fg' },
  [49] = { 'bg' },
}

local EMPTY = {}

function sgr._format_hex(r, g, b)
  return string.format('#%02x%02x%02x', r, g, b)
end

function sgr._resolve_color(codes, i, palette)
  local kind = codes[i + 1]

  if kind == 5 and codes[i + 2] then
    local n = codes[i + 2]

    if n < 16 or not palette then return { color = n, index = i + 2 } end

    local rgb = palette(n)
    return { color = sgr._format_hex(rgb.red, rgb.green, rgb.blue), index = i + 2 }
  end

  if kind == 2 and codes[i + 4] then
    return { color = sgr._format_hex(codes[i + 2], codes[i + 3], codes[i + 4]), index = i + 4 }
  end

  return { index = i }
end

function sgr._apply_style(style, params, palette)
  local codes = {}

  for code in (params:gsub(':', ';') .. ';'):gmatch('([^;]*);') do
    codes[#codes + 1] = tonumber(code) or 0
  end

  local i = 1

  while i <= #codes do
    local code = codes[i]

    if code == 0 then
      style = {}
    elseif FLAGS[code] then
      style[FLAGS[code]] = true
      if code == 4 and codes[i + 1] and params:find('4:', 1, true) then
        style.underline = codes[i + 1] ~= 0 or nil
        i = i + 1
      end
    elseif CLEARS[code] then
      for _, key in ipairs(CLEARS[code]) do
        style[key] = nil
      end
    elseif code >= 30 and code <= 37 then
      style.fg = code - 30
    elseif code >= 90 and code <= 97 then
      style.fg = code - 82
    elseif code >= 40 and code <= 47 then
      style.bg = code - 40
    elseif code >= 100 and code <= 107 then
      style.bg = code - 92
    elseif code == 38 then
      local selection = sgr._resolve_color(codes, i, palette)
      style.fg, i = selection.color, selection.index
    elseif code == 48 then
      local selection = sgr._resolve_color(codes, i, palette)
      style.bg, i = selection.color, selection.index
    elseif code == 58 then
      local selection = sgr._resolve_color(codes, i, palette)
      i = selection.index
    end

    i = i + 1
  end

  return style
end

function sgr._copy_style(style)
  local out = {}

  for key, value in pairs(style) do
    out[key] = value
  end

  return out
end

local Parser = {}
Parser.__index = Parser

function Parser:style(style, params)
  if params == '' or params == '0' then return EMPTY end
  if style ~= EMPTY then return sgr._apply_style(sgr._copy_style(style), params, self.palette) end

  local found = self.cache[params]

  if not found then
    found = sgr._apply_style({}, params, self.palette)
    self.cache[params] = found
  end

  return found
end

function Parser:line(text, row, runs, style)
  if not text:find('\27', 1, true) then
    if next(style) and text ~= '' then runs[#runs + 1] = { row, 0, #text, style } end

    return { text = text, style = style }
  end

  local out, col, from = {}, 0, 1

  while true do
    local at = text:find('\27', from, true)
    local chunk = text:sub(from, (at or 0) - 1)

    if chunk ~= '' then
      out[#out + 1] = chunk
      if next(style) then runs[#runs + 1] = { row, col, col + #chunk, style } end
      col = col + #chunk
    end

    if not at then break end

    local params, final, stop = text:match('^%[([%d;:?]*)([%a@])()', at + 1)

    if params then
      if final == 'm' then
        style = self:style(style, params)
      elseif final == 'C' then
        local gap = tonumber(params) or 1

        out[#out + 1] = string.rep(' ', gap)
        col = col + gap
      end
      from = stop
    else
      from = text:match('^%].-\7()', at + 1) or text:match('^%].-\27\\()', at + 1) or (at + 2)
    end
  end

  return { text = table.concat(out), style = style }
end

function sgr.strip(text)
  local lines = {}

  for line in (text .. '\n'):gmatch('(.-)\n') do
    line = line:gsub('\27%[[%d;:?]*[%a@]', ''):gsub('\27%].-\7', ''):gsub('\27%].-\27\\', ''):gsub('\r$', '')
    lines[#lines + 1] = line:match('[^\r]*$')
  end

  if lines[#lines] == '' then lines[#lines] = nil end

  return table.concat(lines, '\n')
end

function sgr.parse(text, palette)
  local parser = setmetatable({ palette = palette, cache = {} }, Parser)
  local lines, runs, style = {}, {}, EMPTY
  local from, row = 1, 1

  while true do
    local at = text:find('\n', from, true)
    local line = text:sub(from, (at or 0) - 1)

    if line:byte(-1) == 13 then line = line:sub(1, -2) end

    local formatted = parser:line(line, row, runs, style)
    lines[row], style = formatted.text, formatted.style
    row = row + 1

    if not at or at == #text then break end

    from = at + 1
  end

  return { lines = lines, runs = runs }
end

return sgr
