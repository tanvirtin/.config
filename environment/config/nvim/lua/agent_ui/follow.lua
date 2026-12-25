local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local async = lazy('agent_ui.async')
local hub = lazy('agent_ui.session.hub')
local events = lazy('agent_ui.types.events')
local store = lazy('agent_ui.session.store')
local FileWatch = lazy('core.system.FileWatch')
local settings = lazy('agent_ui.settings.follow')

local follow = {}

local followers = {}
local listening = false

function follow.reload_session(session)
  return hub.reload(session)
end

local function own_writes(session)
  if session:running() or session:loading() then return true end

  return session.turn_ended ~= nil and Timer.now() - session.turn_ended < settings:get('grace_ms')
end

function follow.reload(session)
  local follower = followers[session]

  if not follower or follower.loading then return end

  follower.loading = true
  follower.seen = follower.path and FileWatch.fingerprint(follower.path) or follower.seen

  local operation = follow.reload_session(session)
  async.detach(function()
    local changed, err = async.await(operation)
    follower.loading = false

    if err then return end

    if changed then
      session.external = Timer.now()
      session:notify({ kind = events.NOTICE.external })
    end
  end)
  async.drain()
end

function follow.check(session, absorb)
  local follower = followers[session]

  if not follower or follower.loading then return end

  local now = follower.path and FileWatch.fingerprint(follower.path)

  if follower.path and now == follower.seen then return end

  if own_writes(session) then
    follower.grace:after(settings:get('grace_ms'), function()
      follow.check(session, true)
    end)
    return
  end

  if absorb and follower.path then
    follower.seen = now
    return
  end

  follow.reload(session)
end

local function watch_file(session, follower, path)
  follower.path = path
  follower.seen = FileWatch.fingerprint(path)
  follower.watch = FileWatch(path, {
    debounce_ms = settings:get('debounce_ms'),
    on_change = function()
      if followers[session] == follower then follow.check(session) end
    end,
  })
  follower.watch:start()
end

local function visible(follower)
  return follower.visible == nil or follower.visible()
end

local function poll(session, follower)
  follower.poller = Timer():every(settings:get('poll_ms'), function()
    if followers[session] ~= follower or follower.loading then return end

    local path = session.agent and session.agent.find_transcript and session.agent:find_transcript(session.id)

    if path then
      follower.poller:close()
      follower.poller = nil
      return watch_file(session, follower, path)
    end

    if not visible(follower) or not session:can('list') then return end

    async.run(function()
      for _, entry in ipairs(session.connection:list_sessions(session.dir) or {}) do
        if entry.id == session.id then
          local changed = follower.updated and entry.updated_at ~= follower.updated

          follower.updated = entry.updated_at
          if changed and not own_writes(session) then follow.reload(session) end
        end
      end
    end)
  end)
end

function follow.stop(session)
  local follower = followers[session]

  if not follower then return end

  followers[session] = nil
  follower.grace:close()
  if follower.watch then follower.watch:stop() end
  if follower.poller then follower.poller:close() end
end

function follow.start(session, opts)
  if followers[session] or not session.id then return followers[session] end

  if not listening then
    listening = true
    store.on('close', function(closed)
      follow.stop(closed)
    end)
  end

  local follower = { grace = Timer(), visible = opts and opts.visible }
  local path = session.agent and session.agent.find_transcript and session.agent:find_transcript(session.id)

  followers[session] = follower

  if path then
    watch_file(session, follower, path)
  else
    poll(session, follower)
  end

  return follower
end

function follow.is_following(session)
  return followers[session] ~= nil
end

function follow.source(session)
  local follower = followers[session]

  if not follower then return nil end

  return follower.path and 'file' or (follower.poller and 'poll' or 'none')
end

return follow
