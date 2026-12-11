local Block = require('agent.messages.Block')
local types = require('agent.schema.types')
local retry = require('agent.messages.retry')

---@class agent.messages.RetryFeedbackBlock : agent.messages.Block
---@field content agent.messages.ErrorDetail[]|string
---@field retry agent.messages.FeedbackRetryInfo
---@field timestamp number
---@field block_kind 'retry-feedback'
local RetryFeedbackBlock = Block:extend()

RetryFeedbackBlock.block_kind = 'retry-feedback'
RetryFeedbackBlock.fields = {
  content = types.union(types.list(retry.ErrorDetail), types.str),
  retry = retry.FeedbackRetryInfo,
  timestamp = { types.datetime, default_factory = types.now },
}

return RetryFeedbackBlock
