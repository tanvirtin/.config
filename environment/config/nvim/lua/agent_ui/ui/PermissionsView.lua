local lazy = require('core.lazy')

local text = lazy('core.text')
local Timer = lazy('core.Timer')
local fs = lazy('core.system.fs')
local compact = require('compact')
local console = lazy('core.console')
local schema = require('core.schema')
local glyph = lazy('ui.design.glyph')
local client = lazy('agent_ui.client')
local settings = lazy('agent_ui.settings')
local dataclass = require('core.dataclass')
local Surface = require('surfaces.Surface')
local theme = lazy('agent_ui.transcript.theme')
local events = require('agent_ui.types.events')
local permission = require('agent_ui.types.permission')
local LinesComponent = require('ui.components.LinesComponent')

local PermissionsView = Surface:extend()

PermissionsView.ROW = dataclass.enum({ 'grant', 'rule' })

PermissionsView.DECISIONS_SHOWN = 20

PermissionsView.WIDTH = 160

PermissionsView.REFRESH = {
  [events.NOTICE.permissions] = true,
  [events.NOTICE.waiting] = true,
  [events.NOTICE.config] = true,
  [events.KIND.mode] = true,
  [events.KIND.config] = true,
}

PermissionsView.DECISION_LABELS = {
  [permission.DECISION.allow_once] = 'allowed',
  [permission.DECISION.allow_always] = 'always',
  [permission.DECISION.reject_once] = 'refused',
  [permission.DECISION.reject_always] = 'never',
  [permission.DECISION.cancelled] = 'cancelled',
}

function PermissionsView:constructor(session)
  local instance = Surface.constructor(self, { kind = 'permissions', title = 'Permissions · ' .. session.key })

  instance.session = session
  instance._rows = {}

  return instance
end

function PermissionsView.model(session)
  local loaded = client.rules(session.agent, session.dir)
  local mode = session:mode()

  return {
    mode = mode and (mode.name or mode.id) or nil,
    policy = session.get_policy and client.format_policy(session:get_policy()) or nil,
    waiting = session:waiting(),
    grants = session.permissions:grants(),
    supported = client.rules_supported(session.agent),
    rules = loaded.rules,
    problems = loaded.problems,
    decisions = session.permissions:decisions(),
  }
end

function PermissionsView._format_ago(time)
  return time and text.ago(math.max(Timer.now() - time, 0)) or 'just now'
end

function PermissionsView._truncate(text)
  return compact.line(text, PermissionsView.WIDTH)
end

function PermissionsView.footer()
  local own = settings.keymaps:get('permissions')
  local mode = settings.keymaps:get('transcript').cycle_mode

  return string.format(
    '%s revoke or delete · %s mode · %s refresh · %s close',
    own.act,
    mode,
    own.refresh,
    own.close
  )
end

function PermissionsView.render(model)
  local lines, highlights, rows = {}, {}, {}

  local function add(text, hl, row)
    lines[#lines + 1] = text
    if hl then highlights[#highlights + 1] = { row = #lines - 1, from = 0, to = #lines[#lines], hl = hl } end
    if row then rows[#lines] = row end
  end

  local function heading(text, count)
    if #lines > 0 then add('') end
    add(string.format('%s (%d)', text, count), 'UiTitle')
    highlights[#highlights + 1] = { row = #lines - 1, from = 0, to = #lines[#lines], hl = 'UiSurfaceRaised' }
  end

  add('Mode: ' .. (model.mode or 'the agent has none'), 'UiAccent')
  if model.policy then add('Policy: ' .. model.policy, 'UiMuted') end

  heading('Waiting for you', #model.waiting)
  for _, ask in ipairs(model.waiting) do
    add(
      '  ' .. theme.WAITING_ICON[1] .. PermissionsView._truncate(ask.title or ask.tool or 'a question'),
      theme.WAITING_ICON[2]
    )
  end

  local tool_width = 0

  for _, grant in ipairs(model.grants) do
    tool_width = math.max(tool_width, #grant.tool)
  end

  heading('Allowed for this session', #model.grants)
  for _, grant in ipairs(model.grants) do
    add(
      string.format(
        '  ' .. glyph.STATUS.done .. ' %-' .. tool_width .. 's ' .. glyph.SEPARATOR .. '%s',
        grant.tool,
        PermissionsView._format_ago(grant.time)
      ),
      nil,
      { kind = PermissionsView.ROW.grant, grant = grant }
    )
  end
  if #model.grants == 0 then add('  none: "always" answers the agent keeps are saved below', 'UiMuted') end

  heading('Saved by the agent', #model.rules)
  for _, rule in ipairs(model.rules) do
    add(
      string.format(
        '  %-5s %s ' .. glyph.SEPARATOR .. '%s',
        rule.behavior,
        PermissionsView._truncate(rule.text),
        fs.display(rule.path)
      ),
      rule.behavior == permission.BEHAVIOR.deny and 'UiError' or nil,
      { kind = PermissionsView.ROW.rule, rule = rule }
    )
  end
  if not model.supported then add('  this agent does not say where it saves its rules', 'UiMuted') end
  for _, problem in ipairs(model.problems) do
    add('  ! ' .. PermissionsView._truncate(problem), 'UiWarn')
  end

  local shown = math.min(#model.decisions, PermissionsView.DECISIONS_SHOWN)

  heading('Decisions', #model.decisions)
  for i = #model.decisions, #model.decisions - shown + 1, -1 do
    local entry = model.decisions[i]
    local label = PermissionsView.DECISION_LABELS[entry.kind] or entry.kind

    add(
      string.format(
        '  %-9s %s%s ' .. glyph.SEPARATOR .. '%s',
        label,
        PermissionsView._truncate(entry.title or entry.tool),
        entry.label and ('  ' .. PermissionsView._truncate(entry.label)) or '',
        PermissionsView._format_ago(entry.time)
      ),
      permission.allows(entry.kind) and nil or 'UiMuted'
    )
  end

  add('')
  add(PermissionsView.footer(), 'UiMuted')

  return { lines = lines, highlights = highlights, rows = rows }
end

function PermissionsView:refresh()
  local rendered = PermissionsView.render(PermissionsView.model(self.session))
  local lines, highlights, rows = rendered.lines, rendered.highlights, rendered.rows

  self._rows = rows

  if self._body and self._body:is_valid() then self._body:set_content(lines, highlights) end

  return lines
end

function PermissionsView:row()
  return self._body and self._rows[self._body:get_lnum()] or nil
end

function PermissionsView:revoke(tool)
  return self.session.permissions:revoke(tool)
end

function PermissionsView:delete(rule, confirmed)
  local function remove()
    local ok, why = client.remove_rule(rule)

    if not ok then console.notify_now('Agent: could not delete ' .. rule.text .. ': ' .. tostring(why), 'warn') end

    self:refresh()

    return ok, why
  end

  if confirmed then return remove() end

  console.select({ 'Delete', 'Keep' }, {
    prompt = string.format('Delete %s "%s" from %s?', rule.behavior, rule.text, fs.display(rule.path)),
  }, function(choice)
    if choice == 'Delete' then remove() end
  end)
end

function PermissionsView:act()
  local row = self:row()

  if not row then return false end

  if row.kind == PermissionsView.ROW.grant then
    self:revoke(row.grant.tool)
  else
    self:delete(row.rule)
  end

  return true
end

function PermissionsView:close()
  if self._unsubscribe then self._unsubscribe() end
  if self._unclose then self._unclose() end
  self._unsubscribe = nil
  self._unclose = nil

  Surface.close(self)
end

function PermissionsView:open()
  local lines = self:refresh()
  local keys = settings.keymaps:get('transcript')

  self._body = LinesComponent({
    lines = lines,
    filetype = 'agent_ui_permissions',
    wrap = false,
    border = 'rounded',
    title = self.title,
  })
  self:_render_view({
    component = self._body,
    mode = 'popup',
    width = '70vw',
    height = math.min(#lines, 30),
  })
  self:refresh()

  local own = settings.keymaps:get('permissions')

  self._body:set_keymap('n', own.act, function()
    self:act()
  end, 'Revoke the grant, or delete the saved rule, under the cursor')
  self._body:set_keymap('n', own.refresh, function()
    self:refresh()
  end, 'Refresh')
  self._body:set_keymap('n', keys.cycle_mode, function()
    self.session:cycle_mode()
  end, 'Next session mode')

  for _, key in ipairs({ own.close, '<Esc>' }) do
    self._body:set_keymap('n', key, function()
      self:close()
    end, 'Close')
  end

  self._unsubscribe = self.session:subscribe(function(event)
    if PermissionsView.REFRESH[event.kind] and self:is_open() then self:refresh() end
  end)

  self._unclose = client.on('close', function(closed)
    if closed == self.session and self:is_open() then self:close() end
  end)

  self._body:on('BufWipeout', function()
    self:close()
  end)

  self:set_state('ready')

  return self
end

PermissionsView.COMMANDS = {
  revoke = {
    summary = 'Take back a tool allowed for this session, so the user is asked again.',
    params = { { name = 'tool', type = schema.str() } },
    run = function(self, args)
      if not self:revoke(args.tool) then error(args.tool .. ' is not allowed for this session', 0) end
      self:refresh()
    end,
  },
  refresh = {
    summary = 'Read the permissions again.',
    params = {},
    run = function(self)
      self:refresh()
    end,
  },
}

function PermissionsView:snapshot(budget)
  local lines = PermissionsView.render(PermissionsView.model(self.session)).lines

  return string.format('%s: permissions of session %s [%s]\n', self.id, self.session.key, self.state)
    .. compact.text(table.concat(lines, '\n'), budget or compact.BUDGET)
end

return PermissionsView
