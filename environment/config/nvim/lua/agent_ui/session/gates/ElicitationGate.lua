local lazy = require('core.lazy')

local Object = lazy('core.Object')
local async = lazy('agent_ui.async')
local events = lazy('agent_ui.types.events')
local AskGate = require('agent_ui.session.gates.AskGate')
local elicitation = require('agent_ui.types.elicitation')

local ElicitationGate = Object:extend()

function ElicitationGate:_deliver_immediate(entry, value, opts)
  if entry.answer.done then return end

  local session = self.session
  local result = elicitation.answer_of(value)

  if entry.request.id and result.action == elicitation.ACTION.accept and not (opts and opts.completed) then
    self.accepted[entry.request.id] = entry.request
  end

  if entry.notified then session:notify({ kind = events.NOTICE.waiting }) end
  session:emit(events.elicitation(entry.request, result, opts))
  entry.answer:set_result(result)
end

function ElicitationGate:_deliver(entry)
  self:_deliver_immediate(entry, entry.decision, entry.decision_opts)
end

function ElicitationGate:constructor(session)
  local gate

  local queue = AskGate(session, {
    deliver = function(entry)
      ElicitationGate._deliver(gate, entry)
    end,
    cancel = function(entry, opts)
      ElicitationGate._deliver_immediate(
        gate,
        entry,
        opts and opts.answer or elicitation.cancel(),
        opts and opts.event_opts
      )
    end,
  })

  gate = {
    session = session,
    queue = queue,
    pending = queue.pending,
    accepted = {},
  }

  return gate
end

function ElicitationGate:has_pending()
  return self.queue:has_pending()
end

function ElicitationGate:resume()
  self.queue:resume()
end

function ElicitationGate:_build_cancel(entry)
  return function()
    self.queue:cancel(entry, { answer = elicitation.cancel() })
    async.drain()
  end
end

function ElicitationGate:request(request)
  local session = self.session
  local answer = async.Future.new()
  local entry = { request = request, answer = answer }

  self.queue:enqueue(entry)
  answer.cancel = self:_build_cancel(entry)

  if not session.elicit then
    self.queue:resolve(entry, elicitation.decline())
    return answer
  end

  local ok, value = pcall(session.elicit, { request = request, session = session })

  if not ok then
    self.queue:resolve(entry, elicitation.decline())
  elseif async.is_awaitable(value) and not value.done then
    entry.notified = true
    entry.dismiss = value.dismiss
    session:notify({ kind = events.NOTICE.waiting })
    async.detach(function()
      local result, err = async.await(value)
      self.queue:resolve(entry, not err and result or elicitation.decline())
    end)
  elseif async.is_awaitable(value) then
    self.queue:resolve(entry, value.err == nil and value.result or elicitation.decline())
  else
    self.queue:resolve(entry, value)
  end

  return answer
end

function ElicitationGate:complete(id)
  for _, entry in ipairs(self.queue:get_entries()) do
    if entry.request.id == id then
      return self.queue:cancel(entry, { answer = elicitation.accept(), event_opts = { completed = true } })
    end
  end

  local request = self.accepted[id]
  if not request then return end

  self.accepted[id] = nil
  self.session:emit(events.elicitation(request, elicitation.accept(), { completed = true }))
end

function ElicitationGate:waiting()
  local out = {}

  for _, entry in ipairs(self.queue:get_entries()) do
    if not entry.decided then
      out[#out + 1] = { kind = events.ASK.elicitation, id = entry.request.tool, title = entry.request.message }
    end
  end

  return out
end

function ElicitationGate:cancel_all()
  self.queue:cancel_all({ answer = elicitation.cancel() })
end

return ElicitationGate
