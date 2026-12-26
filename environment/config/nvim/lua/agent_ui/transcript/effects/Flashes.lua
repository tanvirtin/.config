local hl = require('ui.hl')
local tone = require('ui.tone')
local Timer = require('core.Timer')
local motion = require('ui.motion')
local Object = require('core.Object')
local layer = require('ui.design.layer')
local Buffer = require('core.editor.Buffer')
local settings = require('agent_ui.settings')
local theme = require('agent_ui.transcript.theme')
local Block = require('agent_ui.transcript.model.Block')

local Flashes = Object:extend()

Flashes.PRIORITY = layer.of('effect')
Flashes.LOOKBACK = 48
Flashes.PULSE = Buffer.namespace('agent_ui.flash')

function Flashes:constructor(buffer, view)
  return { buffer = buffer, view = view, active = {} }
end

function Flashes._resolve_key(block)
  if block.kind == Block.KIND.tool then return block.id end
  if block.kind == Block.KIND.stop then return 'stop:' .. block.start end
end

function Flashes._is_failed(block)
  return block.status == Block.STATUS.failed or (block.kind == Block.KIND.stop and block.reason ~= 'end_turn')
end

function Flashes:scan(blocks, now)
  if theme.reduced() then return false end

  local ms = settings.transcript:get('flash_ms')

  for index = #blocks, math.max(#blocks - Flashes.LOOKBACK + 1, 1), -1 do
    local block = blocks[index]

    local key = Flashes._resolve_key(block)

    if key and block.finished and now - block.finished < ms then
      local flash = self.active[key] or {}

      flash.row, flash.started = block.start, block.finished
      flash.tone = Flashes._is_failed(block) and tone.ERROR or tone.ACCENT
      self.active[key] = flash
    end
  end

  return next(self.active) ~= nil
end

function Flashes:observe()
  return self:scan(self.view.document.blocks, Timer.now())
end

function Flashes:_read_line(row)
  local lines = self.view and self.view.document and self.view.document.lines
  local line = lines and lines[row + 1]

  if line ~= nil then return line end

  return self.buffer:get_lines(row, row + 1)[1] or ''
end

function Flashes:pulse(flash, progress)
  local step = motion.steps(hl.FLASH_STEPS, motion.ease.out_cubic(progress))

  if
    flash.mark_id ~= nil
    and flash.last_step == step
    and flash.last_row == flash.row
    and flash.last_tone == flash.tone
  then
    return
  end

  local line = self:_read_line(flash.row)

  flash.mark_id = self.buffer:set_extmark(Flashes.PULSE, flash.row, 0, {
    id = flash.mark_id,
    end_col = #line,
    hl_group = tone.flash(flash.tone, step),
    priority = Flashes.PRIORITY,
  })
  flash.last_step = step
  flash.last_row = flash.row
  flash.last_tone = flash.tone
end

function Flashes:step(now)
  local ms = settings.transcript:get('flash_ms')

  for id, flash in pairs(self.active) do
    local progress = ms > 0 and (now - flash.started) / ms or 1

    if progress >= 1 then
      if flash.mark_id then self.buffer:del_extmark(Flashes.PULSE, flash.mark_id) end
      self.active[id] = nil
    else
      self:pulse(flash, progress)
    end
  end

  local active = next(self.active) ~= nil

  if not active then self.buffer:clear_namespace(Flashes.PULSE) end

  return active
end

return Flashes
