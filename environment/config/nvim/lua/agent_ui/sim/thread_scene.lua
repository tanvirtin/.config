local jsonrpc = require('acp.jsonrpc')
local surfaces = require('surfaces')
local async = require('agent_ui.async')
local hub = require('agent_ui.session.hub')
local mail = require('agent_ui.types.mail')
local Buffer = require('core.editor.Buffer')
local Scene = require('agent_ui.sim.scene')
local ThreadPanel = require('agent_ui.picker.ThreadPanel')

local ThreadScene = {}

local state = {}

local function new_session()
  return hub.start({ dir = '/w' }):wait()
end

local function find(id)
  for _, session in ipairs(hub.sessions('/w')) do
    if session.id == id then return session end
  end
end

local function finish(session)
  local agent = session.connection and session.connection.transport

  if not agent then return end

  for i = #agent.sent, 1, -1 do
    local message = agent.sent[i]

    if message.method == 'session/prompt' and message.id ~= nil and not message.sim_answered then
      message.sim_answered = true

      agent:push(jsonrpc.result(message.id, { stopReason = 'end_turn' }))
      async.drain()

      return
    end
  end
end

function ThreadScene.start()
  local id = Scene.start()

  state.lead = find(id)
  state.peer = new_session()
  state.lone = new_session()

  return { lead = state.lead.key, peer = state.peer.key, lone = state.lone.key }
end

function ThreadScene.deliver(to, from, text)
  local target = assert(state[to], 'unknown recipient ' .. tostring(to))
  local source = assert(state[from], 'unknown sender ' .. tostring(from))

  hub.send(target, mail.wrap(source.key, text))
  async.drain()
  finish(target)

  return true
end

function ThreadScene.thread()
  ThreadScene.deliver('peer', 'lead', 'Can you check the flaky spec before I land this?')
  ThreadScene.deliver('lead', 'peer', 'Following_spec fails on the second run, but only in the agent_ui suite.')
  ThreadScene.deliver(
    'peer',
    'lead',
    'That sounds like the fake agent reusing its session id. I left a note in the worktree: '
      .. 'the second run loads the previous history, so the turn counter starts high and the '
      .. 'assertion compares two different totals.'
  )

  return true
end

function ThreadScene.empty()
  return state.lone.key
end

function ThreadScene.overflow()
  local text = string.rep('The turn keeps running and the assertion waits for the fake agent to finish. ', 24)

  ThreadScene.deliver('peer', 'lead', text)

  return true
end

function ThreadScene.open(which)
  local session = assert(state[which], 'unknown session ' .. tostring(which))

  state.panel = ThreadPanel.launch({ session = session })

  return session.key
end

function ThreadScene.rect()
  local panel = assert(state.panel, 'no panel is open')
  local bufnr = panel:get_bufnr()
  local win = bufnr and Buffer(bufnr):get_windows()[1]

  if not win or not win:is_valid() then return nil end

  local row, col = unpack(win:get_position())
  local width, height = win:get_width(), win:get_height()

  return { row = row, col = col, width = width, height = height, border = 1 }
end

function ThreadScene.close()
  if state.panel then state.panel:close() end

  state.panel = nil

  surfaces.close_all()

  return true
end

return ThreadScene
