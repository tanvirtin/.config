local schema = require('agent.schema')
local RunInstructionSource = require('agent.messages.RunInstructionSource')
local AgentInstructionSource = require('agent.messages.AgentInstructionSource')
local ToolsetInstructionSource = require('agent.messages.ToolsetInstructionSource')
local CapabilityInstructionSource = require('agent.messages.CapabilityInstructionSource')

local instruction_sources = schema.tagged('kind', {
  AgentInstructionSource,
  ToolsetInstructionSource,
  CapabilityInstructionSource,
  RunInstructionSource,
}, true)

return instruction_sources
