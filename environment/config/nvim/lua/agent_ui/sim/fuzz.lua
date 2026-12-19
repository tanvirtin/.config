local object = require('core.utils.object')

local fuzz = {}

local MODULUS = 2147483648

local function rng(seed)
  local state = seed % MODULUS

  return function(n)
    state = (state * 1103515245 + 12345) % MODULUS

    return math.floor(state / 65536) % n + 1
  end
end

local TOOLS = { 'Bash', 'Edit', 'WebFetch' }
local DECISIONS = { 'allow_once', 'allow_always', 'reject_once' }

function fuzz.steps(seed, length)
  local pick = rng(seed)
  local steps = {}
  local running, closed = false, false
  local asked, answered = 0, {}

  local function open_ask()
    for i = 1, asked do
      if not answered[i] then return i end
    end
  end

  for _ = 1, length or 30 do
    if closed then break end

    local roll = pick(100)

    if not running then
      steps[#steps + 1] = { 'send', 'p' .. pick(1000) }
      running = true
    elseif roll <= 15 then
      steps[#steps + 1] = { 'advance', pick(20) * 50 }
    elseif roll <= 40 then
      steps[#steps + 1] = { 'say', 'chunk' .. pick(1000) }
    elseif roll <= 60 then
      asked = asked + 1
      steps[#steps + 1] = { 'ask', TOOLS[pick(#TOOLS)] }
    elseif roll <= 80 then
      local index = open_ask()

      if index then
        answered[index] = true
        steps[#steps + 1] = { 'answer', index, DECISIONS[pick(#DECISIONS)] }
      end
    elseif roll <= 97 then
      local index = open_ask()

      while index do
        answered[index] = true
        steps[#steps + 1] = { 'answer', index, 'allow_once' }
        index = open_ask()
      end

      steps[#steps + 1] = { 'finish' }
      running = false
    else
      steps[#steps + 1] = { 'crash' }
      closed = true
    end
  end

  return steps
end

function fuzz.dump(steps)
  local lines = { 'return {' }

  for _, step in ipairs(steps) do
    lines[#lines + 1] = '  ' .. object.inspect(step, { newline = '', indent = '' }) .. ','
  end

  lines[#lines + 1] = '}'

  return table.concat(lines, '\n')
end

return fuzz
