local text = require('core.text')
local Object = require('core.Object')
local console = require('core.console')
local Buffer = require('core.editor.Buffer')
local clock = require('ui.clock')
local layer = require('ui.design.layer')
local tokens = require('ui.design.motion')
local palette = require('ui.design.color')

local shimmer = {}

shimmer.STEPS = palette.RAMP.shimmer.steps
shimmer.BAND = shimmer.STEPS
shimmer.PERIOD = tokens.PERIOD.shimmer
shimmer.NAMESPACE = Buffer.namespace('ui.shimmer')
shimmer.PRIORITY = layer.of('effect')

function shimmer.group(tint, step)
  return 'UiShimmer' .. tint .. step
end

-- The band holds one cell per ramp step and moves one cell per clock step, so a
-- sweep never stalls or double-steps between frames. A seven-cell word crosses
-- the band in PERIOD.shimmer; longer words take proportionally longer.
local function head(width, now)
  local span = math.max(1, width + shimmer.BAND)
  local at = math.floor((now or 0) / tokens.STEP_MS) % span

  return at - shimmer.BAND
end

local function step_at(cell, start)
  local offset = cell - start

  if offset < 0 or offset >= shimmer.BAND then return nil end

  return 1 + math.floor(offset * (shimmer.STEPS - 1) / (shimmer.BAND - 1) + 0.5)
end

function shimmer.cells(value, now)
  local cells, at = {}, 0
  local start = head(text.width(value), now)
  local byte = 0

  for _, char in ipairs(text.chars(value)) do
    local wide = text.width(char)

    cells[#cells + 1] = { char = char, from = byte, to = byte + #char, step = step_at(at + (wide - 1) / 2, start) }
    at, byte = at + wide, byte + #char
  end

  return cells
end

function shimmer.chunks(value, tint, now, base)
  local out = {}

  for _, cell in ipairs(shimmer.cells(value, now)) do
    local group = cell.step and shimmer.group(tint, cell.step) or base
    local last = out[#out]

    if last and last[2] == group then
      last[1] = last[1] .. cell.char
    else
      out[#out + 1] = { cell.char, group }
    end
  end

  return out
end

local Shimmer = Object:extend()

function Shimmer:constructor(buffer, opts)
  return {
    buffer = buffer,
    row = opts.row,
    from = opts.from,
    to = opts.to,
    tint = opts.tint,
    visible = opts.visible,
    key = 'ui.shimmer:' .. buffer.bufnr .. ':' .. opts.row,
  }
end

function Shimmer:span()
  if not self.buffer:is_valid() or self.row >= self.buffer:get_line_count() then return nil end

  local line = self.buffer:get_lines(self.row, self.row + 1)[1] or ''

  if #line < self.to then return nil end

  return line:sub(self.from + 1, self.to)
end

function Shimmer:paint(now)
  local span = self:span()

  self.buffer:clear_namespace(shimmer.NAMESPACE, self.row, self.row + 1)

  if not span then return false end

  for _, cell in ipairs(shimmer.cells(span, now)) do
    if cell.step then
      self.buffer:set_extmark(shimmer.NAMESPACE, self.row, self.from + cell.from, {
        end_col = self.from + cell.to,
        hl_group = shimmer.group(self.tint, cell.step),
        priority = shimmer.PRIORITY,
      })
    end
  end

  return true
end

function Shimmer:start(now)
  if not self:paint(now) then return self end

  clock.add(self.key, function(at)
    if self:paint(at) then return true end

    self:stop()

    return false
  end, {
    rate = clock.RATE.step,
    visible = self.visible,
    on_error = function(err)
      self:stop()
      console.notify_now('shimmer stopped: ' .. tostring(err), 'warn')
    end,
  })

  return self
end

function Shimmer:running()
  return clock.has(self.key)
end

function Shimmer:stop()
  clock.remove(self.key)
  self.buffer:clear_namespace(shimmer.NAMESPACE, self.row, self.row + 1)

  return self
end

shimmer.Shimmer = Shimmer

return shimmer
