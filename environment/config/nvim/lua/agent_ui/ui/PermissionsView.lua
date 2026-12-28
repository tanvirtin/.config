local lazy = require('core.lazy')

local text = lazy('core.text')
local pact = require('ui.pact')
local Timer = lazy('core.Timer')
local fs = lazy('core.system.fs')
local compact = require('compact')
local console = lazy('core.console')
local schema = require('core.schema')
local glyph = lazy('ui.design.glyph')
local client = lazy('agent_ui.client')
local Surface = require('surfaces.Surface')
local settings = require('agent_ui.settings')
local theme = lazy('agent_ui.transcript.theme')
local events = require('agent_ui.types.events')
local permission = require('agent_ui.types.permission')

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
  instance._handle = nil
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
  local projected, err = pact.render('permissions_view', 'PermissionsView', {
    initial_ports = { perms = { model = built.projection } },
    on_intent = handlers and function(envelope)
      local fn = handlers[envelope.intent]
      if fn then fn(envelope) end
    end or nil,
  })
  if err then error(err) end

  return {
    lines = projected.plan.lines,
    highlights = pact.build_highlights(projected.plan),
    plan = projected.plan,
    channel = projected.ports.perms,
    rules_by_id = built.rules_by_id,
  }
end

function PermissionsView:revoke(tool)
  return self.session.permissions:revoke(tool)
end

function PermissionsView:refresh()
  local built = PermissionsView._project_model(PermissionsView.model(self.session))

  self._rules_by_id = built.rules_by_id

  if self._handle and self._handle:is_valid() then
    self._handle.ports.perms:push('model', built.projection)
    return self._handle.plan.lines
  end

  local projected, err = pact.render('permissions_view', 'PermissionsView', {
    initial_ports = { perms = { model = built.projection } },
  })
  if err then error(err) end

  return projected.plan.lines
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
  if not self._handle or not self._handle:is_valid() then return false end

  return self._handle:dispatch('act')
end

function PermissionsView:close()
  if self._unsubscribe then self._unsubscribe() end
  if self._unclose then self._unclose() end
  self._unsubscribe = nil
  self._unclose = nil

  Surface.close(self)
end

function PermissionsView:open()
  local built = PermissionsView._project_model(PermissionsView.model(self.session))
  local keys = settings.keymaps:get('transcript')
  local own = settings.keymaps:get('permissions')

  self._rules_by_id = built.rules_by_id

  local handle, err = pact.mount('permissions_view', 'PermissionsView', {
    filetype = 'agent_ui_permissions',
    initial_ports = { perms = { model = built.projection } },
    window = {
      mode = 'popup',
      border = 'rounded',
      title = self.title,
      width = '70vw',
      max_height = 30,
      win_options = { wrap = false },
    },
    on_intent = function(envelope)
      if envelope.intent == 'act_grant' then
        self:revoke(envelope.args[1])
      elseif envelope.intent == 'act_rule' then
        local rule = self._rules_by_id[envelope.args[1]]
        if rule then self:delete(rule) end
      end
    end,
    keys = {
      [own.act] = {
        function()
          self:act()
        end,
        desc = 'Revoke the grant, or delete the saved rule, under the cursor',
      },
      [own.refresh] = {
        function()
          self:refresh()
        end,
        desc = 'Refresh',
      },
      [keys.cycle_mode] = {
        function()
          self.session:cycle_mode()
        end,
        desc = 'Next session mode',
      },
      [own.close] = {
        function()
          self:close()
        end,
        desc = 'Close',
      },
      ['<Esc>'] = {
        function()
          self:close()
        end,
        desc = 'Close',
      },
    },
    on_close = function()
      self:close()
    end,
  })
  if err then error(err) end

  self._handle = handle
  self._view = handle
  self._body = handle

  self._unsubscribe = self.session:subscribe(function(event)
    if PermissionsView.REFRESH[event.kind] and self:is_open() then self:refresh() end
  end)

  self._unclose = client.on('close', function(closed)
    if closed == self.session and self:is_open() then self:close() end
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
