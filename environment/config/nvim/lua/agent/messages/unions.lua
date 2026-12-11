local schema = require('agent.schema')
local TextBlock = require('agent.messages.TextBlock')
local FileBlock = require('agent.messages.FileBlock')
local PromptBlock = require('agent.messages.PromptBlock')
local SpeechBlock = require('agent.messages.SpeechBlock')
local ThinkingBlock = require('agent.messages.ThinkingBlock')
local ToolCallBlock = require('agent.messages.ToolCallBlock')
local CapabilityBlock = require('agent.messages.CapabilityBlock')
local CompactionBlock = require('agent.messages.CompactionBlock')
local ToolReturnBlock = require('agent.messages.ToolReturnBlock')
local SystemPromptBlock = require('agent.messages.SystemPromptBlock')
local RetryFeedbackBlock = require('agent.messages.RetryFeedbackBlock')
local NativeToolCallBlock = require('agent.messages.NativeToolCallBlock')
local InstructionDeltaBlock = require('agent.messages.InstructionDeltaBlock')
local NativeToolReturnBlock = require('agent.messages.NativeToolReturnBlock')
local ToolSearchCallBlock = require('agent.messages.ToolSearchCallBlock')
local CapabilityLoadDeltaBlock = require('agent.messages.CapabilityLoadDeltaBlock')
local LoadCapabilityCallBlock = require('agent.messages.LoadCapabilityCallBlock')
local ModelSettingsDeltaBlock = require('agent.messages.ModelSettingsDeltaBlock')
local ToolSearchReturnBlock = require('agent.messages.ToolSearchReturnBlock')
local InstructionBaselineBlock = require('agent.messages.InstructionBaselineBlock')
local LoadCapabilityReturnBlock = require('agent.messages.LoadCapabilityReturnBlock')
local NativeToolSearchCallBlock = require('agent.messages.NativeToolSearchCallBlock')
local ToolAvailabilityDeltaBlock = require('agent.messages.ToolAvailabilityDeltaBlock')
local NativeToolSearchReturnBlock = require('agent.messages.NativeToolSearchReturnBlock')

local unions = {}

unions.request = schema.tagged('block_kind', {
  PromptBlock,
  SystemPromptBlock,
  ToolReturnBlock,
  RetryFeedbackBlock,
  SpeechBlock,
  ToolSearchReturnBlock,
  LoadCapabilityReturnBlock,
  CapabilityBlock,
  CompactionBlock,
  InstructionBaselineBlock,
  InstructionDeltaBlock,
  CapabilityLoadDeltaBlock,
  ToolAvailabilityDeltaBlock,
  ModelSettingsDeltaBlock,
})

unions.response = schema.tagged('block_kind', {
  TextBlock,
  ThinkingBlock,
  ToolCallBlock,
  NativeToolCallBlock,
  ToolSearchCallBlock,
  NativeToolReturnBlock,
  NativeToolSearchReturnBlock,
  NativeToolSearchCallBlock,
  LoadCapabilityCallBlock,
  SpeechBlock,
  FileBlock,
  CompactionBlock,
})

return unions
