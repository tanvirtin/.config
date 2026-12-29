local lazy = require('core.lazy')

local hl = lazy('ui.hl')
local tone = lazy('ui.tone')
local vex = require('ui.vex')
local Timer = lazy('core.Timer')
local motion = lazy('ui.motion')
local Object = lazy('core.Object')
local layer = lazy('ui.design.layer')
local object = lazy('core.utils.object')
local settings = lazy('agent_ui.settings')
local Buffer = require('core.editor.Buffer')
local theme = lazy('agent_ui.transcript.theme')
local EVENT = require('agent_ui.types.events').KIND
local Block = lazy('agent_ui.transcript.model.Block')
local plan_summary = lazy('agent_ui.transcript.model.plan_summary')

local PlanPanel = Object:extend()

PlanPanel.ZINDEX = 40
PlanPanel.PULSE = Buffer.namespace('agent_ui.plan.pulse')

function PlanPanel:constructor(animator)
  return {
    handle = nil,
    buffer = nil,
    anchor = nil,
    model = nil,
    pinned = false,
    dismissed = false,
    animator = animator,
    statuses = nil,
    flashes = {},
    flash_marks = {},
    summary = nil,
    history = nil,
    scanned = 0,
    tail = nil,
    entries = nil,
    plan_turn = nil,
  }
end

function PlanPanel:_latest(source)
  if type(source) == 'table' and type(source.get_plan) == 'function' then
    local plan = source:get_plan()

    if not plan then return {} end

    return { entries = plan.entries, turn = plan.turn }
  end

  local history = source

  if history ~= self.history or #history < self.scanned or history[self.scanned] ~= self.tail then
    self.history, self.scanned, self.entries, self.tail = history, 0, nil, nil
  end

  for i = #history, self.scanned + 1, -1 do
    if history[i].kind == EVENT.plan then
      self.entries = history[i].entries or {}
      break
    end
  end

  self.scanned, self.tail = #history, history[#history]

  return { entries = self.entries }
end

function PlanPanel:is_shown()
  return self.handle ~= nil and self.handle:is_valid()
end

function PlanPanel:wanted(entries)
  if not entries or #entries == 0 or self.dismissed then return false end

  return self.pinned or plan_summary.unfinished(entries)
end

function PlanPanel:_plot(window, built)
  local width = math.min(built.width, math.max(window:get_width() - 4, 10))

  return {
    win = window.win_id,
    row = 0,
    col = window:get_width(),
    width = width,
    height = built.height,
  }
end

function PlanPanel:_apply_bar(bar)
  local pixels = bar and theme.meter(bar.done, bar.total, bar.width, 'UiAccent')

  self.handle:set_overlay(bar and bar.row or 0, bar and bar.col or 0, pixels)
end

function PlanPanel:_mount(window, built)
  self.plotted = self:_plot(window, built)
  local plan, plan_err = vex.render_view('agent_ui.transcript.plan_panel', 'PlanPanel', { model = built.model })
  if plan_err then error(plan_err) end

  local handle, err = vex.mount_plan(plan, {
    window = object.extend({
      mode = 'popup',
      relative = 'win',
      anchor = 'NE',
      style = 'minimal',
      border = 'rounded',
      focusable = false,
      enter = false,
      zindex = PlanPanel.ZINDEX,
      wrap = false,
      winhl = 'Normal:UiNormal,FloatBorder:UiMuted',
    }, self.plotted),
  })
  if err then error(err) end

  self.handle = handle
  self.buffer = Buffer(handle:get_bufnr())
  self.anchor = window.win_id
  self.model = built.model
  self.summary = built
  self.flash_marks = {}
  self:_apply_bar(built.bar)
end

function PlanPanel:_step(now)
  if not self:is_shown() or not self.summary then
    self.flashes = {}
    self.flash_marks = {}

    return false
  end

  local ms = settings.transcript:get('flash_ms')
  local alive = {}
  local buffer = self.buffer
  local lines = self.handle.plan and self.handle.plan.lines or {}

  for index, started in pairs(self.flashes) do
    local progress = (now - started) / ms
    local tracked = self.flash_marks[index]

    if progress >= 1 then
      if tracked and tracked.id then buffer:del_extmark(PlanPanel.PULSE, tracked.id) end
      self.flash_marks[index] = nil
    else
      local step = motion.steps(hl.FLASH_STEPS, motion.ease.out_cubic(progress))

      if not tracked or tracked.step ~= step then
        local line = lines[index + 1] or ''
        local id = buffer:set_extmark(PlanPanel.PULSE, index, 0, {
          id = tracked and tracked.id,
          end_col = #line,
          hl_group = tone.flash(tone.ACCENT, step),
          priority = layer.of('effect'),
        })

        self.flash_marks[index] = { id = id, step = step }
      end

      alive[index] = started
    end
  end

  self.flashes = alive

  if next(alive) == nil then
    buffer:clear_namespace(PlanPanel.PULSE)
    self.flash_marks = {}
  end

  return next(alive) ~= nil
end

function PlanPanel:_watch(entries)
  local previous = self.statuses

  self.statuses = {}

  for i, entry in ipairs(entries) do
    self.statuses[i] = entry.status
  end

  if not previous or not self.animator or theme.reduced() then return end

  local now = Timer.now()

  for i, status in ipairs(self.statuses) do
    if status == Block.STATUS.completed and previous[i] and previous[i] ~= status then self.flashes[i] = now end
  end

  if next(self.flashes) then self.animator:add('plan_flash', function(at)
    return self:_step(at)
  end) end
end

function PlanPanel:hide()
  if self.handle then self.handle:unmount() end

  self.handle, self.buffer, self.anchor, self.model, self.summary, self.plotted = nil, nil, nil, nil, nil, nil
  self.statuses, self.flashes, self.flash_marks = nil, {}, {}
end

function PlanPanel:update(history, window)
  local latest = self:_latest(history)
  local entries, turn = latest and latest.entries, latest and latest.turn

  if turn ~= nil and self.plan_turn ~= nil and turn ~= self.plan_turn then
    self.dismissed = false
    self.pinned = false
  end
  if turn ~= nil then self.plan_turn = turn end

  if not window or not window:is_valid() or not self:wanted(entries) then return self:hide() end

  local built = plan_summary.build_model(entries)

  self:_watch(entries)

  if self:is_shown() and self.anchor ~= window.win_id then self:hide() end

  if self:is_shown() then
    local plotted = self:_plot(window, built)

    if not object.deep_equal(plotted, self.plotted) then
      self.plotted = plotted
      self.handle:set_config(plotted)
    end

    if not object.deep_equal(self.model, built.model) then
      local plan, plan_err = vex.render_view('agent_ui.transcript.plan_panel', 'PlanPanel', { model = built.model })
      if plan_err then error(plan_err) end
      self.handle:update(plan)
      self.model = built.model
      self.summary = built
      self.flash_marks = {}
      self:_apply_bar(built.bar)
    end
  else
    self:_mount(window, built)
  end
end

function PlanPanel:reset()
  self.pinned = false
  self.dismissed = false
  self.plan_turn = nil
  self.history, self.scanned, self.tail, self.entries = nil, 0, nil, nil
  self:hide()
end

function PlanPanel:toggle(history, window)
  if self:is_shown() then
    self.pinned, self.dismissed = false, true
    return self:hide()
  end

  self.pinned, self.dismissed = true, false
  self:update(history, window)
end

return PlanPanel
