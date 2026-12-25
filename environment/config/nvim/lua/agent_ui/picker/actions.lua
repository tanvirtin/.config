local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local async = lazy('agent_ui.async')
local client = lazy('agent_ui.client')
local notice = lazy('agent_ui.ui.notice')
local display = lazy('agent_ui.ui.display')
local confirm = lazy('agent_ui.settings.sessions')
local transcript = lazy('agent_ui.transcript.view')
local ComposerStore = lazy('agent_ui.composer.Store')
local stored_cache = require('agent_ui.picker.stored_cache')
local StoredSession = require('agent_ui.picker.StoredSession')

local actions = {}

local function open_here(session)
  transcript.open(session, { source = display.get_source() })
end

function actions:_load_stored()
  for _, name in ipairs(client.agents()) do
    local operation = client.list(self._dir, name)
    async.detach(function()
      local listed, err = async.await(operation)
      if err then
        return Timer.schedule(function()
          self:_listed()
        end)
      end

      Timer.schedule(function()
        local kept, fresh, cached = {}, {}, {}

        for _, entry in ipairs(self._stored) do
          if entry.agent ~= name then kept[#kept + 1] = entry end
        end

        for _, entry in ipairs(listed or {}) do
          local stored =
            StoredSession({ id = entry.id, title = entry.title, updated_at = entry.updated_at, agent = name })
          cached[#cached + 1] = stored
          if not entry.session then fresh[#fresh + 1] = stored end
        end

        for _, entry in ipairs(fresh) do
          kept[#kept + 1] = entry
        end

        stored_cache.put(self._dir, name, cached)

        self._stored = kept
        self:_listed()
      end)
    end)
  end

  async.drain()
end

function actions:_open(session)
  self:close()
  self._loading = nil

  Timer.schedule(function()
    if session.state ~= 'closed' then open_here(session) end
  end)

  return self
end

function actions:_resume(entry)
  if not self:_begin_loading(entry) then return self end

  local operation = client.load({
    dir = self._dir,
    agent = entry.agent,
    id = entry.id,
    title = entry.title,
    on_session = function(session)
      Timer.schedule(function()
        if self:is_open() and session.state ~= 'closed' then self:_open(session) end
      end)
    end,
  })
  async.detach(function()
    local session, err = async.await(operation)
    Timer.schedule(function()
      if err then
        self:_end_loading()
        return notice.warn('could not resume: ' .. tostring(err))
      end
      if self:is_open() then self:_open(session) end
    end)
  end)
  async.drain()

  return self
end

function actions:_start(name)
  self:close()

  Timer.schedule(function()
    local operation = client.start({ agent = name, dir = self._dir })
    async.detach(function()
      local session, err = async.await(operation)
      if err then return notice.warn('could not start ' .. name .. ': ' .. tostring(err)) end

      Timer.schedule(function()
        open_here(session)
      end)
    end)
    async.drain()
  end)

  return self
end

function actions:_selected_row()
  if self._mode ~= 'sessions' then return nil end

  return self._filtered[self._selected]
end

function actions:fork()
  if self._compose or self._loading then return self end

  if self._listing then self:_end_listing() end

  local row = self:_selected_row()

  if row and row.session then return self:_fork_live(row.session) end
  if row and row.stored then return self:_fork_stored(row.stored) end

  return self
end

function actions:_fork_live(session)
  if not session:can('fork') then
    notice.info('this agent cannot fork sessions')

    return self
  end

  local operation = client.fork(session)
  async.detach(function()
    local forked, err = async.await(operation)
    Timer.schedule(function()
      if err then return notice.warn('could not fork: ' .. tostring(err)) end

      self:_open(forked)
    end)
  end)
  async.drain()

  return self
end

function actions:_fork_stored(entry)
  local spec = client.agent(entry.agent)

  if not spec or not spec.fork_at_message then
    notice.info('this agent cannot fork sessions')

    return self
  end

  if not self:_begin_loading(entry) then return self end

  local operation = client.load({ dir = self._dir, agent = entry.agent, id = entry.id, title = entry.title })
  async.detach(function()
    local session, err = async.await(operation)
    Timer.schedule(function()
      self:_end_loading()

      if err then return notice.warn('could not load: ' .. tostring(err)) end

      self:_fork_live(session)
    end)
  end)
  async.drain()

  return self
end

function actions:delete()
  if self._compose or self._loading then return self end

  if self._listing then self:_end_listing() end

  local row = self:_selected_row()

  if not row or not row.stored then return self end

  local entry = row.stored

  if not self._pending_delete or self._pending_delete.entry ~= entry then return self:_confirm_delete(entry) end

  self._pending_delete = nil

  local operation = client.delete({ dir = self._dir, agent = entry.agent, id = entry.id })
  async.detach(function()
    local _, err = async.await(operation)
    Timer.schedule(function()
      if err then return notice.warn(tostring(err)) end

      local kept = {}

      for _, stored in ipairs(self._stored) do
        if stored.agent ~= entry.agent or stored.id ~= entry.id then kept[#kept + 1] = stored end
      end

      stored_cache.remove(self._dir, entry.agent, entry.id)
      if not ComposerStore.save(self._dir, entry.agent, entry.id, nil) then
        notice.warn('Could not remove saved draft')
      end

      self._stored = kept
      self:refresh()
    end)
  end)
  async.drain()

  return self
end

function actions:_confirm_delete(entry)
  local pending = { entry = entry }
  self._pending_delete = pending
  self:refresh()

  Timer.defer(confirm:get('confirm_ms'), function()
    if self._pending_delete ~= pending then return end

    self._pending_delete = nil
    self:refresh()
  end)

  return self
end

return actions
