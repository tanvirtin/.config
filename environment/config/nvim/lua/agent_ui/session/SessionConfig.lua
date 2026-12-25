local lazy = require('core.lazy')

local Object = lazy('core.Object')
local policy = require('acp.policy')
local console = lazy('core.console')
local async = lazy('agent_ui.async')
local object = lazy('core.utils.object')
local config = lazy('agent_ui.types.config')
local events = lazy('agent_ui.types.events')

local SessionConfig = Object:extend()

SessionConfig.MODE = 'mode'

function SessionConfig:constructor(session)
  return { session = session, _option_seq = {} }
end

function SessionConfig:_changed()
  self.session:notify({ kind = events.NOTICE.config })
end

function SessionConfig:_reconcile_permissions()
  local session = self.session
  local mode_map = type(session.agent) == 'table' and session.agent.modes or nil
  local choice = config.current(config.find(session.options, SessionConfig.MODE))
  local mode = policy.resolve_mode(choice and { id = choice.value, name = choice.name } or nil, mode_map)

  if mode == policy.MODE.ask or mode == policy.MODE.plan then session.auto_edits = nil end

  local gate = session.permissions

  if type(gate) == 'table' and type(gate.reconcile) == 'function' then gate:reconcile() end
end

function SessionConfig:_replace_options(options)
  local next_options = options
  if not config.find(options, SessionConfig.MODE) then
    local existing = config.find(self.session.options, SessionConfig.MODE)
    if existing and existing.preserved == true then
      next_options = {}
      for i, option in ipairs(options) do
        next_options[i] = option
      end
      next_options[#next_options + 1] = existing
    end
  end

  self.session.options = next_options
end

function SessionConfig:apply(event)
  local session = self.session
  local K = events.KIND

  if event.kind == K.config then
    self:_replace_options(event.options)
    self:_reconcile_permissions()
  elseif event.kind == K.mode then
    local option = self:option(SessionConfig.MODE)

    if option then option.current = event.id end
    self:_reconcile_permissions()
  elseif event.kind == K.commands then
    session.commands = event.commands
  end
end

function SessionConfig:configure(options)
  if type(options) ~= 'table' or #options == 0 then return end

  self:_replace_options(options)
  self:_changed()
  self:_reconcile_permissions()
end

function SessionConfig:option(key)
  return config.find(self.session.options, key)
end

function SessionConfig:choice(key)
  return config.current(self:option(key))
end

function SessionConfig:mode()
  local choice = self:choice(SessionConfig.MODE)

  return choice and { id = choice.value, name = choice.name } or nil
end

function SessionConfig:mode_choices()
  local option = self:option(SessionConfig.MODE)

  return object.map(function(choice)
    return { id = choice.value, name = choice.name, description = choice.description }
  end, option and option.choices or {})
end

function SessionConfig:set_option(id, value)
  local session = self.session
  local seq = (self._option_seq[id] or 0) + 1
  local mode_option = self:option(SessionConfig.MODE)
  local is_mode = mode_option ~= nil and mode_option.id == id

  self._option_seq[id] = seq
  if is_mode then
    self._pending_mode, self._pending_mode_seq = value, seq
  end

  return async.run(function()
    local options, err = session.connection:set_option(session.id, id, value)

    if is_mode and self._pending_mode_seq == seq then
      self._pending_mode, self._pending_mode_seq = nil, nil
    end
    if err then
      console.warn('Agent: could not change ' .. tostring(id) .. ': ' .. tostring(err))
      error(err, 0)
    end
    if self._option_seq[id] ~= seq then return options end

    if options then
      self:_replace_options(options)
    else
      local option = config.find(session.options, id)

      if option then option.current = value end
    end

    self:_changed()
    if is_mode then self:_reconcile_permissions() end

    return options
  end)
end

function SessionConfig:set_mode(id)
  local option = self:option(SessionConfig.MODE)

  if not option then return nil end

  return self.session:set_option(option.id, id)
end

function SessionConfig:cycle_mode()
  local session = self.session
  local available = session:mode_choices()
  local current = session:mode()
  local active = self._pending_mode or (current and current.id)

  if #available == 0 then return nil end

  local index = 0

  for i, mode in ipairs(available) do
    if active and mode.id == active then index = i end
  end

  return session:set_mode(available[index % #available + 1].id)
end

return SessionConfig
