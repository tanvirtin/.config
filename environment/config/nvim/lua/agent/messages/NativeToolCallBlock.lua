local ToolCallBlock = require('agent.messages.ToolCallBlock')

---@class agent.messages.NativeToolCallBlock : agent.messages.ToolCallBlock
---@field block_kind 'native-tool-call'
local NativeToolCallBlock = ToolCallBlock:extend()

NativeToolCallBlock.block_kind = 'native-tool-call'

return NativeToolCallBlock
