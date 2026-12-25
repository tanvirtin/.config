local Object = require('core.Object')

local Turn = Object:extend()

Turn.CANCEL_INTENT = {
  stop = 'stop',
  send_next = 'send_next',
}

function Turn:constructor(id, draft)
  return {
    id = id,
    draft = draft,
    cancel_intent = nil,
    text = {},
    permissions = {},
  }
end

function Turn:append_text(chunk)
  self.text[#self.text + 1] = chunk
end

function Turn:add_permission(tool, allowed)
  self.permissions[#self.permissions + 1] = { tool = tool, allowed = allowed }
end

function Turn:get_text()
  return table.concat(self.text, '')
end

function Turn:mark_cancelling(intent)
  self.cancel_intent = intent or Turn.CANCEL_INTENT.stop
end

function Turn:should_send_next()
  return self.cancel_intent == Turn.CANCEL_INTENT.send_next
end

return Turn
