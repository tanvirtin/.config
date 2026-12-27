local lazy = require('core.lazy')

local Timer = require('core.Timer')
local console = lazy('core.console')
local Object = require('core.Object')
local async = require('agent_ui.async')
local core_list = lazy('core.utils.list')
local dataclass = require('core.dataclass')
local Turn = require('agent_ui.session.Turn')
local buffers = require('core.editor.buffers')
local events = require('agent_ui.types.events')
local EditLog = require('agent_ui.edits.EditLog')
local content = require('agent_ui.types.content')
local editor_context = require('agent_ui.context')
local permissions = require('agent_ui.permissions')
local Watch = require('agent_ui.session.queue.Watch')
local session_types = require('agent_ui.types.session')
local Subagents = require('agent_ui.session.Subagents')
local TurnAudit = require('agent_ui.session.TurnAudit')
local SessionConfig = require('agent_ui.session.Config')
local History = require('agent_ui.session.history.History')
local steering = require('agent_ui.session.queue.steering')
local instructions = require('agent_ui.types.instructions')
local PromptQueue = require('agent_ui.session.queue.PromptQueue')
local EditAttribution = require('agent_ui.session.EditAttribution')
local BackgroundAgents = require('agent_ui.session.BackgroundAgents')
local PermissionGate = require('agent_ui.session.gates.PermissionGate')
local ElicitationGate = require('agent_ui.session.gates.ElicitationGate')

local K = events.KIND

local Session = Object:extend()

Session.STATE = dataclass.enum({ 'idle', 'running', 'cancelling', 'loading', 'reloading', 'lost', 'closed' })

Session.SENT = dataclass.enum({ 'started', 'queued', 'steered' })

Session.RETURNED = dataclass.enum({ 'interrupted', 'failed', 'disconnected' })

Session.TRANSITIONS = {
  idle = { running = true, loading = true, reloading = true, lost = true, closed = true },
  running = { cancelling = true, idle = true, lost = true, closed = true },
  cancelling = { idle = true, lost = true, closed = true },
  loading = { idle = true, lost = true, closed = true },
  reloading = { idle = true, lost = true, closed = true },
  lost = { idle = true, closed = true },
  closed = {},
}

local STATE_EVENTS = { [K.config] = true, [K.mode] = true, [K.commands] = true, [K.subagent] = true }

function Session.is_state_event(event)
  return STATE_EVENTS[event.kind] == true
end

function Session._build_lines_reader(dir)
  return function(path)
    return buffers.lines_of(editor_context.absolute(path, dir))
  end
end

function Session:constructor(opts)
  local session = {
    key = opts.key,
    label = opts.label,
    id = opts.id,
    agent = opts.agent,
    dir = opts.dir,
    connection = opts.connection,
    approve = opts.approve or permissions.new(),
    elicit = opts.elicit,
    admit = opts.admit,
    parent = opts.parent,
    depth = opts.depth or 0,
    allow_exec = opts.allow_exec == true,
    read_only = opts.read_only == true,
    ceiling = opts.ceiling,
    allowed_tools = opts.allowed_tools,
    meta = opts.meta,
    endpoint_pool = opts.endpoint_pool,
    title = opts.title,
    on_lost = opts.on_lost,
    notify_parent = opts.notify_parent,
    state = Session.STATE.idle,
    options = {},
    commands = {},
    _listeners = {},
    _tools = {},
    _turn = nil,
    _turn_seq = 0,
    _last_outcome = nil,
    _instructed = nil,
    _cancel_timed_out = nil,
    auto_edits = nil,
    turn_ended = nil,
    edits = EditLog(opts.file_lines or Session._build_lines_reader(opts.dir)),
  }

  session.log = History()
  session.history = session.log.events
  session.times = session.log.times
  session.permissions = PermissionGate(session, opts.grants)
  session.pending = session.permissions.pending
  session.elicitations = ElicitationGate(session)
  session.prompts = PromptQueue(session)
  session.queue = session.prompts.items
  session.watch = Watch(session)
  session.config = SessionConfig(session)
  session.subagents = Subagents(session)
  session.background = opts.agent and opts.agent.background_agents and BackgroundAgents(session) or nil
  session.attribution = EditAttribution(session)
  session.audit = TurnAudit(session, opts.modified)
  session.children = session.subagents.children

  return session
end

function Session:subscribe(fn)
  local listener = { fn = fn }

  self._listeners[#self._listeners + 1] = listener

  return function()
    for i, candidate in ipairs(self._listeners) do
      if candidate == listener then table.remove(self._listeners, i) end
    end
  end
end

function Session:notify(event)
  for _, listener in ipairs(core_list.slice(self._listeners)) do
    local ok, err = pcall(listener.fn, event, self)

    if not ok then console.warn('Agent: a session listener failed: ' .. tostring(err)) end
  end
end

function Session:emit(event)
  if self.log:append(event) then self:notify(self.log:last()) end
end

function Session:transition(state)
  if state == self.state then return self end

  if not Session.TRANSITIONS[self.state][state] then
    error(string.format('session %s cannot go from %s to %s', tostring(self.key), self.state, state), 2)
  end

  self.state = state

  return self
end

function Session:loading()
  return self.state == Session.STATE.loading or self.state == Session.STATE.reloading
end

function Session:running()
  return self.state == Session.STATE.running
end

function Session:is_cancelling()
  return self.state == Session.STATE.cancelling
end

function Session:idle()
  return self.state == Session.STATE.idle
end

function Session:lost()
  return self.state == Session.STATE.lost
end

function Session:has_pending_asks()
  return self.permissions:has_pending() or self.elicitations:has_pending()
end

function Session:waiting()
  return core_list.extend(self.permissions:waiting(), self.elicitations:waiting())
end

function Session:get_status()
  local waiting = self:waiting()
  local queued = self.prompts:size()
  local state

  if self.state == Session.STATE.closed then
    state = 'closed'
  elseif #waiting > 0 then
    state = 'waiting'
  elseif self.state == Session.STATE.running or self.state == Session.STATE.cancelling then
    state = self.state
  elseif self:loading() or self.state == Session.STATE.lost then
    state = self.state
  elseif queued > 0 then
    state = 'queued'
  else
    state = Session.STATE.idle
  end

  return {
    state = state,
    lifecycle = self.state,
    waiting = waiting[1],
    queued = queued,
    outcome = self._last_outcome,
  }
end

function Session:can(name)
  local connection = self.connection

  return type(connection) == 'table' and connection.capabilities ~= nil and connection:capabilities()[name] == true
end

function Session:steering()
  local current = self._steering

  if current and current.connection == self.connection then return current end
  if current then current:settle() end

  self._steering = steering.create(self)
  return self._steering
end

function Session:is_steer_waiting(event)
  local current = self._steering

  return current ~= nil and type(current.is_waiting) == 'function' and current:is_waiting(event) == true
end

function Session:handle(event)
  if events.TOOL[event.kind] and event.id then self.attribution:settle_soon() end

  if event.kind == K.tool_call then
    self._tools[event.id] = event.name

    if not event.parent then self.watch:open(Watch.KIND.tool, event.id, { name = event.name, title = event.title }) end
  elseif event.kind == K.tool_update then
    event.name = event.name or self._tools[event.id]

    if not event.parent and events.TOOL_FINISHED[event.status] then
      self.watch:settle(Watch.KIND.tool, event.id, { status = event.status, output = event.output })
    end
  elseif event.kind == K.title then
    self.title = session_types.title(event.title) or self.title
  elseif event.kind == K.message and self._turn and not event.parent then
    self._turn:append_text(event.text)
  end

  self:emit(event)

  if self.background and events.TOOL[event.kind] then self.background:scan(event) end
end

function Session:_on_event(event)
  if self.state == Session.STATE.closed then return end
  if
    self._cancel_timed_out
    and not self:loading()
    and not event.parent
    and (event.kind == K.message or event.kind == K.thought)
  then
    return
  end
  if Session.is_state_event(event) then
    if event.kind == K.subagent then
      self.subagents:apply(event)
    else
      self.config:apply(event)
    end

    return self:notify(event)
  end

  if event.kind == K.delegation then return end
  if self:is_cancelling() then return end
  if event.kind == K.user and event.text then event.text = editor_context.strip_echoed(event.text) end

  self:handle(event)
end

function Session:record_permission(tool, allowed)
  if self._turn then self._turn:add_permission(tool, allowed) end
end

function Session:_return_queued(reason, draft)
  local returned = self.prompts:take_all()

  if draft then table.insert(returned, 1, draft) end
  if #returned > 0 then self:notify({ kind = events.NOTICE.returned, texts = returned, reason = reason }) end

  return returned
end

function Session:suspend(reason)
  if self.state == Session.STATE.lost or self.state == Session.STATE.closed then return self end

  local running = self:running()
  if self.log:replaying() then self.log:end_replay(false) end

  if running and self._turn and self._turn.draft then
    self:_return_queued(Session.RETURNED.disconnected, self._turn.draft)
  end

  self:transition(Session.STATE.lost)
  self.permissions:cancel_all()
  self.elicitations:cancel_all()
  if self.on_lost then self.on_lost(self, reason) end

  return self
end

function Session:adopt_title(title)
  if self.title or type(title) ~= 'string' or title == '' then return false end

  self:handle(events.new({ kind = K.title, title = title }))

  return true
end

function Session:_look_up_title()
  if self.title or not self:can('list') then return end

  async.run(function()
    local stored = self.connection:list_sessions(self.dir)

    for _, entry in ipairs(stored or {}) do
      if entry.id == self.id then return self:adopt_title(entry.title) end
    end
  end)
end

function Session:_note_unasked()
  if self.auto_edits or #self.audit:unasked_edits() == 0 then return end

  self.auto_edits = true
  self:notify({ kind = events.NOTICE.config })
end

function Session:_cancel_active_turn()
  self:steering():settle()

  local returned = self:_return_queued(Session.RETURNED.interrupted)

  self.elicitations:cancel_all()

  if self.state ~= Session.STATE.running then return returned end

  if self._turn then self._turn:mark_cancelling(Turn.CANCEL_INTENT.stop) end
  self:transition(Session.STATE.cancelling)
  self.attribution:settle(true)
  self.turn_ended = Timer.now()
  self._last_outcome = { reason = events.STOP_REASON.cancelled }
  self:emit(events.stop(events.STOP_REASON.cancelled))
  self.watch:turn_ended(events.STOP_REASON.cancelled)
  self:_look_up_title()
  self:_note_unasked()

  self.connection:cancel(self.id)
  self.permissions:cancel_all()
  self.log:close_terminals()

  return returned
end

function Session:dispose(opts)
  opts = opts or {}
  if self.state == Session.STATE.closed then return self end

  local running = self:running()
  if self.log:replaying() then self.log:end_replay(false) end

  if running and opts.disconnected and self._turn and self._turn.draft then
    self:_return_queued(Session.RETURNED.disconnected, self._turn.draft)
  end

  self.subagents:detach_all()
  if self.background then self.background:stop() end
  self.watch:clear()

  if opts.cancel_turn then
    self:_cancel_active_turn()
  else
    self.permissions:dismiss_all()
    self.elicitations:cancel_all()
  end

  self.permissions:close()
  self.log:close_terminals()
  self:transition(Session.STATE.closed)

  if opts.detach and self.id and self.connection and self.connection.detach then self.connection:detach(self.id) end
  if opts.return_queued then self:_return_queued(opts.return_queued) end
  if opts.note then self:emit(events.error(opts.note)) end

  return self
end

function Session:_on_close(reason)
  if self.state == Session.STATE.lost or self.state == Session.STATE.closed then return end
  if self.on_lost then return self:suspend(reason) end

  local running = self:running()
  self:dispose({
    disconnected = true,
    detach = true,
    note = not running and reason or nil,
  })
end

function Session:attach()
  self.connection:attach(self.id, {
    event = function(event)
      self:_on_event(event)
    end,
    permission = function(request)
      return self.permissions:request(request)
    end,
    elicitation = function(request)
      return self.elicitations:request(request)
    end,
    elicitation_complete = function(id)
      self.elicitations:complete(id)
    end,
    close = function(reason)
      self:_on_close(reason)
    end,
  })

  return self
end

function Session:_active_content()
  local active = { categories = {}, names = {}, kinds = {} }
  local list = self.history or {}

  for _, event in ipairs(list) do
    active.kinds[event.kind] = true
    if event.category then active.categories[event.category] = true end
    if event.name then active.names[event.name] = true end
    if event.title then active.names[event.title] = true end
  end

  return active
end

function Session:_system()
  local system = type(self.agent) == 'table' and self.agent.system or nil

  if type(system) ~= 'string' or system == '' then return nil end

  local extra = instructions.text(self:_active_content())

  return extra ~= '' and (system .. '\n\n' .. extra) or system
end

function Session:_needs_instructions(system)
  system = system or self:_system()

  return not self._instructed and type(system) == 'string' and system ~= '' and not self:can('system_prompt')
end

function Session:_resume_cancelled()
  if self.prompts:size() == 0 then return end

  Timer.defer(0, function()
    self.prompts:drain()
  end)
end

function Session:prompt(text, context, opts)
  if self:running() then return nil, 'a turn is already running in this session' end
  if self:loading() then return nil, 'this session is loading' end
  if self.state == Session.STATE.lost then return nil, 'this session is restarting' end
  if self.state == Session.STATE.closed then return nil, 'this session is closed' end
  if self:is_cancelling() then return nil, PromptQueue.BUSY end
  if self.admit and not self.admit(self) then return nil, PromptQueue.BUSY end

  self._cancel_timed_out = nil
  self.watch:prompted(opts)

  self:transition(Session.STATE.running)
  self._turn_seq = self._turn_seq + 1
  local turn = Turn(self._turn_seq, opts and opts.draft)
  self._turn = turn

  if not (opts and opts.shown) then
    self:emit(events.prompt(text, { selections = content.labels(context, { skip_inline = true }) }))
  end

  local continue_paused = opts and opts.continue_paused
  local instruct, payload
  if not continue_paused then
    local system = self:_system()
    instruct = self:_needs_instructions(system)
    payload = content.prompt(text, context, instruct and system and editor_context.instructions(system) or nil)
  end

  return async.run(function()
    local reason, err
    if continue_paused then
      reason, err = self.connection:continue_paused_turn(self.id)
    else
      reason, err = self.connection:prompt(self.id, payload)
    end

    if not err and instruct then self._instructed = true end

    local cancelling = self:is_cancelling() or turn.cancel_intent == Turn.CANCEL_INTENT.stop
    local send_next = turn:should_send_next()

    if self._turn == turn then self._turn = nil end
    self:steering():settle()

    if self:running() or self:is_cancelling() then self:transition(Session.STATE.idle) end
    if self.permissions:has_pending() then self.permissions:dismiss_all() end

    if cancelling then
      self._cancel_timed_out = err ~= nil
      self._last_outcome = { reason = events.STOP_REASON.cancelled }
      self:_resume_cancelled()

      return {
        stop_reason = events.STOP_REASON.cancelled,
        text = turn:get_text(),
        permissions = turn.permissions,
      }
    end

    if err then
      self.turn_ended = Timer.now()
      self._last_outcome = { reason = 'error', error = tostring(err) }
      self:emit(events.error(tostring(err)))
      self:emit(events.stop('error'))
      self.watch:turn_ended('error')
      self:_return_queued(Session.RETURNED.failed)

      return nil, err
    end

    self.attribution:settle(true)
    self.turn_ended = Timer.now()
    self._last_outcome = { reason = reason }
    self:emit(events.stop(reason))
    self.watch:turn_ended(reason)
    self:_look_up_title()
    self:_note_unasked()

    if (reason ~= events.STOP_REASON.cancelled or send_next) and self.prompts:size() > 0 then
      Timer.defer(0, function()
        self.prompts:drain()
      end)
    end

    return { stop_reason = reason, text = turn:get_text(), permissions = turn.permissions }
  end)
end

function Session:reattach(connection)
  if self.state ~= Session.STATE.lost then return nil, 'this session is not lost' end

  self.connection = connection
  self._cancel_timed_out = nil

  self:transition(Session.STATE.idle)
  self:attach()
  self.subagents:reattach()

  return self
end

function Session:close_lost(note)
  return self:dispose({
    detach = true,
    return_queued = Session.RETURNED.failed,
    note = note,
  })
end

function Session:inform_parent(text)
  if not self.parent or not self.notify_parent then return false end

  local ok, err = pcall(self.notify_parent, text)
  if not ok then return false, err end
  return true
end

function Session:record_edit(diff)
  return self.attribution:record(diff)
end

function Session:enqueue(text, context, opts)
  if self.state == Session.STATE.closed then return nil, 'this session is closed' end

  self.prompts:enqueue(text, context, opts)

  return self
end

function Session:steer(text, context)
  if self.state == Session.STATE.closed then return nil, 'this session is closed' end

  return self.prompts:steer(text, context)
end

function Session:_queued(text, context, opts)
  local _, err = self:enqueue(text, context, opts)

  if err then return nil, err end

  return { how = Session.SENT.queued }
end

function Session:submit(text, context, opts)
  if self:loading() or self:is_cancelling() or self.state == Session.STATE.lost then
    return self:_queued(text, context, opts)
  end

  if self:running() then
    if not (opts and opts.steer) then return self:_queued(text, context, opts) end

    local task, err = self:steer(text, context)

    if err then return nil, err end

    return { how = task and Session.SENT.steered or Session.SENT.queued, task = task }
  end

  if self.admit and not self.admit(self) then return self:_queued(text, context, opts) end

  local task, err = self:prompt(text, context, opts)

  if err then return nil, err end

  return { how = Session.SENT.started, task = task }
end

function Session:queued()
  return self.prompts:queued()
end

function Session:usage()
  return self.log:get_usage()
end

function Session:begin_load()
  self:transition(Session.STATE.loading)
end

function Session:continue_paused_turn()
  local task, err = self:prompt(nil, nil, { shown = true, continue_paused = true })
  if err then self:emit(events.error(err)) end

  return task
end

function Session:end_load(has_paused_turn)
  local loading = self.state == Session.STATE.loading
  if loading then
    self:transition(Session.STATE.idle)
    self:notify({ kind = events.NOTICE.loaded })
  end

  if has_paused_turn and self:continue_paused_turn() then return end

  if loading and self.prompts:size() > 0 then self.prompts:drain() end
end

function Session:begin_replay()
  self.log:begin_replay()
  self:transition(Session.STATE.reloading)
end

function Session:end_replay(ok)
  local notice = self.log:end_replay(ok)

  if self.state == Session.STATE.reloading then self:transition(Session.STATE.idle) end

  if notice then self:notify({ kind = notice }) end
  if ok and self.prompts:size() > 0 then self.prompts:drain() end

  return notice ~= nil
end

function Session:configure(options)
  self.config:configure(options)
end

function Session:option(key)
  return self.config:option(key)
end

function Session:choice(key)
  return self.config:choice(key)
end

function Session:get_policy()
  if type(self.approve) == 'table' and type(self.approve.get_effective) == 'function' then
    return self.approve:get_effective(self)
  end

  return permissions.get_effective(self)
end

function Session:mode()
  return self.config:mode()
end

function Session:mode_choices()
  return self.config:mode_choices()
end

function Session:set_option(id, value)
  return self.config:set_option(id, value)
end

function Session:set_mode(id)
  return self.config:set_mode(id)
end

function Session:cycle_mode()
  return self.config:cycle_mode()
end

function Session:send_now(slot)
  if self.state == Session.STATE.closed then return nil, 'this session is closed' end
  if not self.prompts:promote(slot) then return nil, 'nothing is queued there' end

  if not self:running() then
    self.prompts:drain()

    return true
  end

  if self._turn then self._turn:mark_cancelling(Turn.CANCEL_INTENT.send_next) end
  self.elicitations:cancel_all()
  self.connection:cancel(self.id)
  self.permissions:cancel_all()

  return true
end

function Session:cancel()
  return self:_cancel_active_turn()
end

function Session:shutdown()
  return self:dispose({ cancel_turn = true })
end

function Session:close()
  if self.state == Session.STATE.closed then return end

  self:shutdown()

  local connection, id = self.connection, self.id

  return async.run(function()
    connection:close_session(id)
  end)
end

return Session
