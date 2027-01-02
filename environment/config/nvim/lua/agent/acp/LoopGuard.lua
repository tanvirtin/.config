local json = require('core.utils.json')
local object = require('core.utils.object')
local Object = require('core.Object')

local LoopGuard = Object:extend()

LoopGuard.EXACT_NUDGE = 2
LoopGuard.EXACT_WARN = 3
LoopGuard.EXACT_STOP = 4
LoopGuard.PATTERN_NUDGE = 4
LoopGuard.PATTERN_STOP = 8

function LoopGuard:constructor()
  return {
    last_round = nil,
    repetitions = 0,
    last_pattern = nil,
    pattern_repetitions = 0,
  }
end

function LoopGuard:reset()
  self.last_round = nil
  self.repetitions = 0
  self.last_pattern = nil
  self.pattern_repetitions = 0
end

function LoopGuard._decode_args(raw)
  if type(raw) == 'table' then return raw end
  if type(raw) ~= 'string' or raw == '' then return nil end

  local ok, decoded = pcall(json.decode, raw)
  return ok and type(decoded) == 'table' and decoded or raw
end

function LoopGuard._normalize_text(value)
  return (value:gsub('%d+,%d+p', '<range>'):gsub('%-%d+', '-<n>'):gsub('%d+', '<n>'):gsub('%s+', ' '):sub(1, 64))
end

function LoopGuard._normalize_target(args)
  if type(args) ~= 'table' then return nil end

  if type(args.path) == 'string' and args.path ~= '' then return 'path:' .. args.path end
  if type(args.bufnr) == 'number' then return 'buf:' .. tostring(args.bufnr) end

  for _, key in ipairs({ 'command', 'code', 'query' }) do
    if type(args[key]) == 'string' and args[key] ~= '' then
      return key .. ':' .. LoopGuard._normalize_text(args[key])
    end
  end

  return nil
end

function LoopGuard._describe_call(call)
  local target = LoopGuard._normalize_target(call.args)

  return target and (call.name .. ' (' .. target .. ')') or call.name
end

function LoopGuard._build_pattern(round)
  local pattern = {}

  for index, call in ipairs(round) do
    local target = LoopGuard._normalize_target(call.args)
    if not target then return nil end
    pattern[index] = call.name .. ':' .. target
  end

  return table.concat(pattern, '|')
end

function LoopGuard._collect_round(response, request)
  local round = {}
  if response and response.kind == 'response' then
    for _, block in ipairs(response.blocks) do
      if block.block_kind == 'tool-call' then
        round[#round + 1] = { name = block.tool_name, args = LoopGuard._decode_args(block.raw_arguments) }
      end
    end
  end

  local returns = {}
  for _, block in ipairs(request and request.blocks or {}) do
    if block.block_kind == 'tool-return' then returns[#returns + 1] = block end
  end

  if #round == 0 or #round ~= #returns then return nil end

  for index, block in ipairs(returns) do
    round[index].content = block.content
    round[index].outcome = block.outcome
  end

  return round
end

function LoopGuard:inspect(response, request)
  local round = LoopGuard._collect_round(response, request)
  if not round then
    self:reset()
    return nil
  end

  self.repetitions = object.deep_equal(round, self.last_round) and self.repetitions + 1 or 1
  self.last_round = round

  if self.repetitions >= LoopGuard.EXACT_STOP then
    return {
      action = 'stop',
      message = 'Stopped after four identical tool rounds with unchanged results (' .. LoopGuard._describe_call(
        round[1]
      ) .. ').',
    }
  end
  if self.repetitions == LoopGuard.EXACT_WARN then
    return {
      action = 'nudge',
      message = 'You repeated the exact same '
        .. LoopGuard._describe_call(round[1])
        .. ' call again. One more identical call ends this turn; change approach or answer the user.',
    }
  end
  if self.repetitions == LoopGuard.EXACT_NUDGE then
    return {
      action = 'nudge',
      message = 'You repeated the exact same '
        .. LoopGuard._describe_call(round[1])
        .. ' call with unchanged output. Do not repeat it; act on the result, change approach, or answer the user.',
    }
  end

  local pattern = LoopGuard._build_pattern(round)
  if not pattern then
    self.last_pattern = nil
    self.pattern_repetitions = 0
    return nil
  end

  self.pattern_repetitions = pattern == self.last_pattern and self.pattern_repetitions + 1 or 1
  self.last_pattern = pattern

  if self.pattern_repetitions >= LoopGuard.PATTERN_STOP then
    return {
      action = 'stop',
      message = 'Stopped after repeated ' .. round[1].name .. ' calls on the same target without progress.',
    }
  end
  if self.pattern_repetitions == LoopGuard.PATTERN_NUDGE then
    return {
      action = 'nudge',
      message = 'You have called '
        .. round[1].name
        .. ' on the same target four times in a row. Stop re-reading small slices; read the needed range once, make the edit, or report your findings.',
    }
  end

  return nil
end

return LoopGuard
