local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local RecordedModelSettings = require('agent.messages.RecordedModelSettings')

---@class agent.messages.ModelSettingsDeltaBlock : agent.messages.Block
---@field settings agent.messages.RecordedModelSettings
---@field top_level boolean
---@field block_kind 'model-settings-delta'
local ModelSettingsDeltaBlock = Block:extend()

ModelSettingsDeltaBlock.block_kind = 'model-settings-delta'
ModelSettingsDeltaBlock.fields = {
  settings = RecordedModelSettings,
  top_level = { types.bool, default = false },
}

return ModelSettingsDeltaBlock
