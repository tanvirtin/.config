local text = require('core.text')
local Timer = require('core.Timer')
local Tile = require('ui.pixel.Tile')
local paint = require('ui.pixel.paint')
local Tiles = require('ui.pixel.Tiles')
local object = require('core.utils.object')
local Animation = require('ui.pixel.Animation')
local tokens = require('ui.design.motion')

local max = math.max

local catalog = {}

local PREFIX = 'ui.pixel.components.'

catalog.NAMES = { 'bar', 'ring', 'sparkline', 'badge', 'card', 'loader' }

local function sorted_keys(map)
  local keys = {}

  for key in pairs(map) do
    keys[#keys + 1] = key
  end

  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)

  return keys
end

local function unknown(name)
  error(string.format('unknown component %s (%s)', tostring(name), table.concat(catalog.NAMES, ', ')), 0)
end

function catalog.get(name)
  if type(name) ~= 'string' then unknown(name) end

  local path = PREFIX .. name
  local ok, component = pcall(require, path)

  if ok then return component end
  if tostring(component):find('module \'' .. path .. '\' not found', 1, true) then unknown(name) end

  error(component, 0)
end

function catalog.resolve(name, props)
  local component = catalog.get(name)
  local allowed = component.props
  local given = props or {}

  for _, key in ipairs(sorted_keys(given)) do
    local spec = allowed[key]

    if not spec then
      error(string.format('%s has no prop %s (%s)', name, tostring(key), table.concat(sorted_keys(allowed), ', ')), 0)
    end

    if type(given[key]) ~= spec[1] then
      error(string.format('%s.%s must be a %s, got %s', name, key, spec[1], type(given[key])), 0)
    end
  end

  local resolved = {}

  for key, spec in pairs(allowed) do
    resolved[key] = spec[2]
  end

  for key, value in pairs(given) do
    resolved[key] = value
  end

  return resolved
end

function catalog.frames(component, props)
  if component.frames then return component.frames(props) end
  if props.period_ms then
    return { frames = math.max(1, math.ceil(props.period_ms / tokens.STEP_MS)), period = props.period_ms }
  end

  return { frames = 1 }
end

function catalog.animation(name, props)
  local component = catalog.get(name)

  if component.render and not component.commands then
    error(string.format('%s has no animation, use catalog.render', name), 0)
  end

  local resolved = catalog.resolve(name, props)
  local size = component.size(resolved)
  local cols, rows = size.cols, size.rows
  local timing = catalog.frames(component, resolved)
  local frames, period = timing.frames, timing.period
  local animation

  animation = Animation({
    cols = cols,
    rows = rows,
    frames = frames,
    period_ms = period,
    draw = function(bitmap, index)
      paint.run(bitmap, component.commands(animation.props, bitmap.width, bitmap.height, animation:at(index)))
    end,
  })
  animation.props = resolved

  animation.set = function(self, next)
    local next_props = catalog.resolve(name, next)
    local size = component.size(next_props)
    local next_cols, next_rows = size.cols, size.rows

    if next_cols ~= self.cols or next_rows ~= self.rows then
      self:stop()
      self.cols, self.rows = next_cols, next_rows
    end

    if not object.deep_equal(next_props, self.props) then self:invalidate() end

    self.props = next_props
    local timing = catalog.frames(component, next_props)
    self.frames, self.period_ms = timing.frames, timing.period

    return self
  end

  return animation
end

local function row_width(row)
  local parts = {}

  for _, chunk in ipairs(row) do
    parts[#parts + 1] = chunk[1]
  end

  return text.width(table.concat(parts))
end

function catalog.size_of(name, props)
  local component = catalog.get(name)
  local resolved = catalog.resolve(name, props)

  if not component.render then return component.size(resolved) end

  local rows = component.render(resolved, { pixels = false })
  local cols = 0

  for _, row in ipairs(rows) do
    cols = max(cols, row_width(row))
  end

  return { cols = cols, rows = #rows }
end

function catalog.render(name, props)
  local component = catalog.get(name)
  local resolved = catalog.resolve(name, props)
  local tiles = Tiles()
  local lines = {}

  if component.render then
    lines = component.render(resolved, tiles)
  elseif tiles.pixels then
    local size = component.size(resolved)
    local cols, rows = size.cols, size.rows
    local tile =
      tiles:add(cols, rows, component.commands(resolved, cols * Tile.CELL[1], rows * Tile.CELL[2], Timer.now()))

    for row = 1, rows do
      lines[row] = tile:chunks(row)
    end
  else
    lines = component.fallback and component.fallback(resolved) or {}
  end

  return {
    lines = lines,
    release = function()
      tiles:release()
    end,
  }
end

function catalog.describe()
  local lines = {}

  for _, name in ipairs(catalog.NAMES) do
    local props = catalog.get(name).props
    local parts = {}

    for _, key in ipairs(sorted_keys(props)) do
      parts[#parts + 1] = string.format('%s %s=%s', key, props[key][1], tostring(props[key][2]))
    end

    lines[#lines + 1] = name .. ': ' .. table.concat(parts, ', ')
  end

  return lines
end

return catalog
