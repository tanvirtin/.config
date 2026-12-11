local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local sources = require('agent.messages.sources')
local content = require('agent.messages.content')
local UserSource = require('agent.messages.UserSource')

---@class agent.messages.PromptBlock : agent.messages.Block
---@field content string|agent.schema.Model[]
---@field timestamp number
---@field source agent.schema.Model
---@field block_kind 'prompt'
local PromptBlock = Block:extend()

PromptBlock.block_kind = 'prompt'
PromptBlock.fields = {
  content = types.union(types.str, types.list(content.user)),
  timestamp = { types.datetime, default_factory = types.now },
  source = {
    sources,
    default_factory = function()
      return UserSource()
    end,
  },
}

return PromptBlock
