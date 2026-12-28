local lazy = require('core.lazy')

local text = lazy('core.text')
local Timer = lazy('core.Timer')
local fs = lazy('core.system.fs')
local compact = require('compact')
local port = require('ui.pact.port')
local console = lazy('core.console')
local schema = require('core.schema')
local glyph = lazy('ui.design.glyph')
local state = require('ui.pact.state')
local client = lazy('agent_ui.client')
local project = require('ui.pact.project')
local Surface = require('surfaces.Surface')
local settings = require('agent_ui.settings')
local theme = lazy('agent_ui.transcript.theme')
local events = require('agent_ui.types.events')
local permission = require('agent_ui.types.permission')
local pact_view = require('ui.pact.gen.permissions_view')
local LinesComponent = require('ui.components.LinesComponent')

local PermissionsView = Surface:extend()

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
  instance._plan = nil
  instance._rules_by_id = {}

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

function PermissionsView._truncate(value)
  return compact.line(value, PermissionsView.WIDTH)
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

function PermissionsView._project_model(model)
  local waiting = {}
  for index, ask in ipairs(model.waiting) do
    waiting[index] = {
      id = 'w' .. index,
      line = '  ' .. theme.WAITING_ICON[1] .. PermissionsView._truncate(ask.title or ask.tool or 'a question'),
      hl = theme.WAITING_ICON[2] or '',
    }
  end

  local tool_width = 0
  for _, grant in ipairs(model.grants) do
    tool_width = math.max(tool_width, #grant.tool)
  end

  local grants = {}
  for index, grant in ipairs(model.grants) do
    grants[index] = {
      id = 'g' .. index .. ':' .. grant.tool,
      tool = grant.tool,
      line = string.format(
        '  ' .. glyph.STATUS.done .. ' %-' .. tool_width .. 's ' .. glyph.SEPARATOR .. '%s',
        grant.tool,
        PermissionsView._format_ago(grant.time)
      ),
    }
  end

  local rules = {}
  local rules_by_id = {}
  for index, rule in ipairs(model.rules) do
    local id = 'r' .. index
    rules_by_id[id] = rule
    rules[index] = {
      id = id,
      line = string.format(
        '  %-5s %s ' .. glyph.SEPARATOR .. '%s',
        rule.behavior,
        PermissionsView._truncate(rule.text),
        fs.display(rule.path)
      ),
      hl = rule.behavior == permission.BEHAVIOR.deny and 'UiError' or '',
    }
  end

  local problems = {}
  for index, problem in ipairs(model.problems) do
    problems[index] = {
      id = 'p' .. index,
      line = '  ! ' .. PermissionsView._truncate(problem),
    }
  end

  local decisions = {}
  local shown = math.min(#model.decisions, PermissionsView.DECISIONS_SHOWN)
  for i = #model.decisions, #model.decisions - shown + 1, -1 do
    local entry = model.decisions[i]
    local label = PermissionsView.DECISION_LABELS[entry.kind] or entry.kind
    decisions[#decisions + 1] = {
      id = 'd' .. i,
      line = string.format(
        '  %-9s %s%s ' .. glyph.SEPARATOR .. '%s',
        label,
        PermissionsView._truncate(entry.title or entry.tool),
        entry.label and ('  ' .. PermissionsView._truncate(entry.label)) or '',
        PermissionsView._format_ago(entry.time)
      ),
      hl = permission.allows(entry.kind) and '' or 'UiMuted',
    }
  end

  return {
    projection = {
      id = 'permissions',
      mode_line = 'Mode: ' .. (model.mode or 'the agent has none'),
      has_policy = model.policy ~= nil,
      policy_line = model.policy and ('Policy: ' .. model.policy) or '',
      waiting_heading = string.format('Waiting for you (%d)', #model.waiting),
      waiting = waiting,
      grants_heading = string.format('Allowed for this session (%d)', #model.grants),
      grants = grants,
      no_grants = #model.grants == 0,
      rules_heading = string.format('Saved by the agent (%d)', #model.rules),
      rules = rules,
      supported = model.supported == true,
      problems = problems,
      decisions_heading = string.format('Decisions (%d)', #model.decisions),
      decisions = decisions,
      footer = PermissionsView.footer(),
    },
    rules_by_id = rules_by_id,
  }
end

function PermissionsView.render(model, handlers)
  local built = PermissionsView._project_model(model)
  local view_def = pact_view.PermissionsView
  local contract = pact_view.__manifest.ports.PermissionsPort
  local channel = port.create('PermissionsPort', contract, {
    models = pact_view.__manifest.models,
    initial = { model = built.projection },
    handlers = handlers,
  })
  local instance = state.create_instance(view_def, {})
  local resolved = assert(instance:render({ perms = channel }))
  local plan = project.build_plan(resolved, { pixels = false })

  local highlights = {}
  for _, hl in ipairs(plan.highlights) do
    if hl.fill then
      highlights[#highlights + 1] = {
        row = hl.row,
        from = hl.col_start,
        to = hl.col_end,
        hl = hl.fill,
      }
    end
  end

  return {
    lines = plan.lines,
    highlights = highlights,
    plan = plan,
    channel = channel,
    rules_by_id = built.rules_by_id,
  }
end

function PermissionsView:revoke(tool)
  return self.session.permissions:revoke(tool)
end

function PermissionsView:refresh()
  local rendered = PermissionsView.render(PermissionsView.model(self.session))

  self._plan = rendered.plan
  self._channel = rendered.channel
  self._rules_by_id = rendered.rules_by_id

  if self._body and self._body:is_valid() then self._body:set_content(rendered.lines, rendered.highlights) end

  return rendered.lines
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
  if not self._body or not self._plan or not self._channel then return false end

  self._channel.handlers = {
    act_grant = function(envelope)
      self:revoke(envelope.args[1])
    end,
    act_rule = function(envelope)
      local rule = self._rules_by_id[envelope.args[1]]
      if rule then self:delete(rule) end
    end,
  }

  local row = self._body:get_lnum() - 1
  for index = #self._plan.hits, 1, -1 do
    local hit = self._plan.hits[index]
    if row >= hit.row_start and row <= hit.row_end and hit.events.act then
      local target = hit.events.act
      target.instance:run_event(target.handler, 'act')
      return true
    end
  end

  return false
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
