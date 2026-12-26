local lazy = require('core.lazy')

local Object = lazy('core.Object')
local scene = lazy('agent_ui.scene')
local tools = lazy('nvim_mcp.tools')
local async = lazy('agent_ui.async')
local client = lazy('agent_ui.client')
local object = lazy('core.utils.object')
local context = lazy('agent_ui.context')
local notice = lazy('agent_ui.ui.notice')
local Buffer = lazy('core.editor.Buffer')
local settings = lazy('agent_ui.settings')
local swarm = lazy('agent_ui.types.swarm')
local references = lazy('agent_ui.context.references')

local PromptDestination = Object:extend()

function PromptDestination.warn(message)
  notice.warn(message)
end

function PromptDestination:constructor(session, store, display)
  return { session = session, store = store, display = display }
end

function PromptDestination:answers()
  return nil
end

function PromptDestination:label()
  return nil
end

function PromptDestination:keeps_draft()
  return true
end

function PromptDestination:can_prompt()
  return true
end

function PromptDestination:placeholder()
  return 'ask anything · ' .. settings.keymaps:get('composer').slash .. ' for commands'
end

function PromptDestination:hints(add, shown)
  local session, keys = self.session, shown.keys

  if session:running() then
    add(shown.send, 'queue')

    add(keys.steer, 'steer')
    if not shown.inserting then add(keys.interrupt, 'interrupt') end
  else
    add(shown.send, 'send')
  end
end

function PromptDestination:closing() end

function PromptDestination:submit(text, message, opts)
  local session, source, store = self.session, message.source, self.store

  if text == '' then return true end
  if session.state == 'closed' then return false, 'this session has ended; your text is kept' end

  local notes = scene.notes(session, { win = source.win, from = message.from })
  local where = context.build_prompt(message.snapshot, notes)

  local problems
  local target_result =
    references.attach(where, text, session.dir, { max_lines = settings.composer:get('reference_lines') })
  where, problems = target_result.target, target_result.problems

  if #problems > 0 then PromptDestination.warn(table.concat(problems, '; ')) end

  local sent, err = client.send(session, swarm.expand(text) or text, where, object.extend(opts, { draft = text }))

  if err then return false, tostring(err) end

  store:remember(text)

  if Buffer.exists(source.buf) then tools.set_focus(source.win, source.buf) end

  if sent.task then
    async.detach(function()
      local _, turn_err = async.await(sent.task)
      if turn_err and not (self.display and self.display.showing(session)) then
        PromptDestination.warn(tostring(turn_err))
      end
    end)
  end

  return sent
end

return PromptDestination
