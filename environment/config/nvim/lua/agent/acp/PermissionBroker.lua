local Object = require('core.Object')
local jsonrpc = require('acp.jsonrpc')
local policy = require('acp.policy')
local suspend = require('agent.suspend')
local tool_guard = require('agent.acp.tool_guard')

---@class agent.acp.PermissionBroker : core.Object
---@field send fun(message: table)
---@field pending table<string, { done: fun(decision: string), session_id: string, tool: table }>
---@field next_id integer
local PermissionBroker = Object:extend()

function PermissionBroker:constructor(send)
  return {
    send = send,
    pending = {},
    next_id = 0,
  }
end

function PermissionBroker:has_pending()
  return next(self.pending) ~= nil
end

function PermissionBroker:request(session_id, tool_call_id, request, tool)
  request.toolCallId = tool_call_id
  request.status = 'pending'

  return suspend.wait(function(done)
    self.next_id = self.next_id + 1
    local id = 'permission-' .. self.next_id

    self.pending[id] = { done = done, session_id = session_id, tool = tool }
    self.send(jsonrpc.request(id, 'session/request_permission', {
      sessionId = session_id,
      toolCall = request,
      options = {
        { optionId = 'allow', name = 'Allow once', kind = 'allow_once' },
        { optionId = 'reject', name = 'Reject', kind = 'reject_once' },
      },
    }))

    return {
      close = function(_, closed)
        if self.pending[id] then
          self.pending[id] = nil
          self.send(jsonrpc.notification('$/cancel_request', { requestId = id }))
        end

        closed()
      end,
    }
  end)
end

function PermissionBroker:reconcile(session_id, session)
  local snapshot = {}
  for id, entry in pairs(self.pending) do
    if entry.session_id == session_id then snapshot[#snapshot + 1] = { id = id, entry = entry } end
  end

  for _, item in ipairs(snapshot) do
    if self.pending[item.id] == item.entry then
      local action = tool_guard.evaluate(item.entry.tool, session)
      if action == policy.ACTION.deny then
        self.pending[item.id] = nil
        self.send(jsonrpc.notification('$/cancel_request', { requestId = item.id }))
        item.entry.done('denied')
      elseif action == policy.ACTION.allow then
        self.pending[item.id] = nil
        self.send(jsonrpc.notification('$/cancel_request', { requestId = item.id }))
        item.entry.done('allow')
      end
    end
  end
end

function PermissionBroker:resolve_response(id, result)
  local entry = self.pending[id]
  if not entry then return end

  self.pending[id] = nil
  local resolve = entry.done

  if type(result) ~= 'table' then return resolve('cancelled') end

  local outcome = result.outcome
  if type(outcome) ~= 'table' then return resolve('invalid') end
  if outcome.outcome == 'cancelled' then return resolve('cancelled') end
  if outcome.outcome == 'selected' and (outcome.optionId == 'allow' or outcome.optionId == 'reject') then
    return resolve(outcome.optionId)
  end

  resolve('invalid')
end

return PermissionBroker
