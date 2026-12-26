local Object = require('core.Object')
local config = require('agent_ui.types.config')
local updates = require('agent_ui.servers.acp.updates')

local SessionChannel = Object:extend()

SessionChannel.STATE = {
  buffering = 'buffering',
  attached = 'attached',
  detached = 'detached',
}

function SessionChannel:constructor(session_id)
  return {
    id = session_id,
    state = SessionChannel.STATE.buffering,
    listener = nil,
    early_updates = {},
    early_requests = {},
    incoming = {},
    elicitations = {},
    tool_calls = {},
    terminal_links = {},
    model_option_id = nil,
    legacy_mode_option = nil,
  }
end

function SessionChannel:is_buffering()
  return self.state == SessionChannel.STATE.buffering
end

function SessionChannel:attach(listener)
  self.state = SessionChannel.STATE.attached
  self.listener = listener

  local buffered_updates = self.early_updates
  local buffered_requests = self.early_requests
  self.early_updates = {}
  self.early_requests = {}

  return { updates = buffered_updates, requests = buffered_requests }
end

function SessionChannel:detach()
  self.state = SessionChannel.STATE.detached
  self.listener = nil
  self.early_updates = {}
  self.elicitations = {}
  self.tool_calls = {}
  self.terminal_links = {}

  local buffered_requests = self.early_requests
  local open_incoming = self.incoming
  self.early_requests = {}
  self.incoming = {}

  return { requests = buffered_requests, incoming = open_incoming }
end

function SessionChannel:enqueue_update(update)
  if self.state ~= SessionChannel.STATE.buffering then return false end

  self.early_updates[#self.early_updates + 1] = update
  return true
end

function SessionChannel:enqueue_request(message)
  if self.state ~= SessionChannel.STATE.buffering then return false end

  self.early_requests[#self.early_requests + 1] = message
  return true
end

function SessionChannel:take_early_request(rpc_id)
  for index, message in ipairs(self.early_requests) do
    if message.id == rpc_id then
      table.remove(self.early_requests, index)
      return message
    end
  end
end

function SessionChannel:track_incoming(rpc_id, entry)
  self.incoming[rpc_id] = entry
end

function SessionChannel:find_incoming(rpc_id)
  return self.incoming[rpc_id]
end

function SessionChannel:clear_incoming(rpc_id)
  self.incoming[rpc_id] = nil
end

function SessionChannel:clear_all_incoming()
  for rpc_id, entry in pairs(self.incoming) do
    if not entry.future or not entry.future.done then self.incoming[rpc_id] = nil end
  end
end

function SessionChannel:track_elicitation(elicitation_id)
  if elicitation_id then self.elicitations[elicitation_id] = true end
end

function SessionChannel:consume_elicitation(elicitation_id)
  if not elicitation_id or not self.elicitations[elicitation_id] then return false end

  self.elicitations[elicitation_id] = nil
  return true
end

function SessionChannel:track_tool(update)
  if type(update) ~= 'table' or type(update.toolCallId) ~= 'string' then return end

  local kind = update.sessionUpdate
  if kind ~= 'tool_call' and kind ~= 'tool_call_update' then return end

  if update.status == 'completed' or update.status == 'failed' then
    self.tool_calls[update.toolCallId] = nil
    return
  end

  local existing = self.tool_calls[update.toolCallId]
  local raw_input = type(update.rawInput) == 'table' and next(update.rawInput) ~= nil and update.rawInput
    or (existing and existing.raw_input)
    or nil
  local tool_info = updates.resolve_tool(update, raw_input)
  local resolved_name, resolved_input = tool_info.name, tool_info.input
  local name = resolved_name or (existing and existing.name) or nil
  local input = (resolved_name and resolved_input) or (existing and existing.input) or resolved_input
  local category = type(update.kind) == 'string' and update.kind or (existing and existing.kind) or nil

  if raw_input or name or category then
    self.tool_calls[update.toolCallId] = {
      raw_input = raw_input,
      input = input,
      name = name,
      kind = category,
    }
  end
end

function SessionChannel:find_tool(tool_call_id)
  return tool_call_id and self.tool_calls[tool_call_id] or nil
end

function SessionChannel:clear_tools()
  self.tool_calls = {}
end

function SessionChannel:bind_terminal(terminal_id, tool_call_id)
  if terminal_id and tool_call_id then self.terminal_links[terminal_id] = tool_call_id end
end

function SessionChannel:unbind_terminal(terminal_id)
  if terminal_id then self.terminal_links[terminal_id] = nil end
end

function SessionChannel:find_terminal_tool(terminal_id)
  return terminal_id and self.terminal_links[terminal_id] or nil
end

function SessionChannel:track_options(options, has_legacy_modes)
  if type(options) ~= 'table' or #options == 0 then return options end

  local model_option = config.find(options, 'model')
  if model_option and model_option.category == 'model' then
    self.model_option_id = model_option.id
  elseif self.model_option_id == nil then
    self.model_option_id = false
  end

  local mode_option = config.find(options, config.MODE)
  if has_legacy_modes and mode_option then
    self.legacy_mode_option = mode_option
  elseif mode_option and has_legacy_modes == false then
    self.legacy_mode_option = nil
  elseif not mode_option and self.legacy_mode_option then
    local merged = {}
    for index, option in ipairs(options) do
      merged[index] = option
    end
    merged[#merged + 1] = self.legacy_mode_option
    return merged
  end

  return options
end

function SessionChannel:update_legacy_mode(mode_id)
  if self.legacy_mode_option and type(mode_id) == 'string' then self.legacy_mode_option.current = mode_id end
end

function SessionChannel:is_legacy_mode(option_id)
  return self.legacy_mode_option ~= nil and self.legacy_mode_option.id == option_id
end

return SessionChannel
