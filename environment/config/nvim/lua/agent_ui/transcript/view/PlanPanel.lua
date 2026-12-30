local lazy = require('core.lazy')

local hl = lazy('ui.hl')
local tone = lazy('ui.tone')
local vex = require('ui.vex')
local Timer = lazy('core.Timer')
local Object = lazy('core.Object')
local layer = lazy('ui.design.layer')
local object = lazy('core.utils.object')
local settings = lazy('agent_ui.settings')
local Buffer = require('core.editor.Buffer')
local theme = lazy('agent_ui.transcript.theme')
local plans = lazy('agent_ui.transcript.plan_panel')

local PlanPanel = Object:extend()

PlanPanel.ZINDEX = 40
PlanPanel.PULSE = Buffer.namespace('agent_ui.plan.pulse')

function PlanPanel:constructor(animator)
  return { animator = animator, state = plans.initial() }
end

function PlanPanel:is_shown()
  return self.handle ~= nil and self.handle:is_valid()
end

function PlanPanel:_apply_bar(model)
  local bar = model.progress
  local pixels = theme.meter(bar.done, bar.total, bar.width, 'UiAccent')

  self.handle:set_overlay(0, model.bar_col, pixels)
end

function PlanPanel:_mount(window, model, plotted)
  self.plotted = plotted
  local plan, plan_err = vex.render_view('agent_ui.transcript.plan_panel', 'PlanPanel', { model = model })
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
  self.model = model

  self:_apply_bar(model)
end

function PlanPanel:_step(now)
  if not self:is_shown() then return false end

  local frame = plans.frame(self.state, now, settings.transcript:get('flash_ms'), hl.FLASH_STEPS)
  if not object.deep_equal(self.frame, frame) then
    self.frame = #frame > 0 and frame or nil
    self.buffer:clear_namespace(PlanPanel.PULSE)
    for _, mark in ipairs(frame) do
      self.buffer:set_extmark(PlanPanel.PULSE, mark.row, 0, {
        end_col = #self.handle.plan.lines[mark.row + 1],
        hl_group = tone.flash(tone.ACCENT, mark.shade),
        priority = layer.of('effect'),
      })
    end
  end

  return #frame > 0
end

function PlanPanel:hide()
  if self.handle then self.handle:unmount() end

  self.handle, self.buffer, self.anchor, self.model, self.plotted = nil, nil, nil, nil, nil
  self.frame = nil
  plans.stop_pulses(self.state)
  if self.animator then self.animator:cancel('plan_flash') end
end

function PlanPanel:update(history, window, toggle)
  local latest
  if type(history.get_plan) == 'function' then
    latest = history:get_plan()
  else
    latest = plans.read_events(self.state, history)
  end

  local model = plans.resolve(self.state, latest, theme.PLAN_ICONS, toggle == true, self:is_shown())
  if not model or not window or not window:is_valid() then return self:hide() end

  if self.handle and (not self:is_shown() or self.anchor ~= window.win_id) then self:hide() end

  local previous = self.model
  local plotted = plans.place(model, window.win_id, window:get_width())

  if self:is_shown() then
    if not object.deep_equal(plotted, self.plotted) then
      self.plotted = plotted
      self.handle:set_config(plotted)
    end

    if not object.deep_equal(self.model, model) then
      local plan, plan_err = vex.render_view('agent_ui.transcript.plan_panel', 'PlanPanel', { model = model })
      if plan_err then error(plan_err) end
      self.handle:update(plan)
      self.model = model

      if self.frame then self.buffer:clear_namespace(PlanPanel.PULSE) end
      self.frame = nil
      self:_apply_bar(model)
    end
  else
    self:_mount(window, model, plotted)
  end

  if self.animator then
    local started = not theme.reduced() and Timer.now() or nil
    if plans.animate(self.state, previous, model, started) then
      self.animator:add('plan_flash', function(at)
        return self:_step(at)
      end)
    else
      self.animator:cancel('plan_flash')
      if self.frame then self.buffer:clear_namespace(PlanPanel.PULSE) end
      self.frame = nil
    end
  end
end

function PlanPanel:reset()
  self:hide()
  self.state = plans.initial()
end

function PlanPanel:toggle(history, window)
  self:update(history, window, true)
end

return PlanPanel
