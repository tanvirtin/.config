local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local async = lazy('agent_ui.async')
local client = lazy('agent_ui.client')
local notice = lazy('agent_ui.ui.notice')
local Buffer = lazy('core.editor.Buffer')
local Window = lazy('core.editor.Window')
local display = lazy('agent_ui.ui.display')
local confirm = lazy('agent_ui.settings.sessions')
local transcript = lazy('agent_ui.transcript.view')
local stored_cache = require('agent_ui.picker.stored_cache')
local StoredSession = require('agent_ui.picker.StoredSession')

local actions = {}

local function open_here(session)
  local view = display.view()
  local window = Window.get_current()
  local source_win, source_buf

  if view and Buffer.exists(view.source_buf) then
    source_win, source_buf = view.source_win, view.source_buf
  else
    source_win, source_buf = window.win_id, window:get_buffer().bufnr
  end

  transcript.open(session, { source_win = source_win, source_buf = source_buf })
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
        local kept, fresh = {}, {}

        for _, entry in ipairs(self._stored) do
          if entry.agent ~= name then kept[#kept + 1] = entry end
        end

        for _, entry in ipairs(listed or {}) do
          if not entry.session then
            fresh[#fresh + 1] =
              StoredSession({ id = entry.id, title = entry.title, updated_at = entry.updated_at, agent = name })
          end
        end

        for _, entry in ipairs(fresh) do
          kept[#kept + 1] = entry
        end

        stored_cache.put(self._dir, name, fresh)

        self._stored = kept
        self:_listed()
      end)
    end)
  end

  async.drain()
end

function actions:_resume(entry)
  if not self:_begin_loading(entry) then return self end

  local operation = client.load({ dir = self._dir, agent = entry.agent, id = entry.id, title = entry.title })
  async.detach(function()
    local session, err = async.await(operation)
    Timer.schedule(function()
      local was_open = self:is_open()

      self:_end_loading()

      if err then return notice.warn('could not resume: ' .. tostring(err)) end
      if not was_open then return end

      self:close()

      Timer.schedule(function()
        open_here(session)
      end)
    end)
  end)
  async.drain()

  return self
end

function actions:_open(session)
  self:close()

  Timer.schedule(function()
    open_here(session)
  end)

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
  if self._loading then return self end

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
  if self._loading then return self end

  if self._listing then self:_end_listing() end

  local row = self:_selected_row()

  if not row or not row.stored then return self end

  local entry = row.stored

  if self._pending_delete ~= entry.id then return self:_confirm_delete(entry) end

  self._pending_delete = nil

  local operation = client.delete({ dir = self._dir, agent = entry.agent, id = entry.id })
  async.detach(function()
    local _, err = async.await(operation)
    Timer.schedule(function()
      if err then return notice.warn(tostring(err)) end

      local kept = {}

      for _, stored in ipairs(self._stored) do
        if stored.id ~= entry.id then kept[#kept + 1] = stored end
      end

      stored_cache.remove(self._dir, entry.agent, entry.id)

      self._stored = kept
      self:refresh()
    end)
  end)
  async.drain()

  return self
end

function actions:_confirm_delete(entry)
  self._pending_delete = entry.id
  self:refresh()

  Timer.defer(confirm:get('confirm_ms'), function()
    if self._pending_delete ~= entry.id then return end

    self._pending_delete = nil
    self:refresh()
  end)

  return self
end

return actions
