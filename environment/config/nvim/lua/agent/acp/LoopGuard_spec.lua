local LoopGuard = require('agent.acp.LoopGuard')

local eq = assert.are.same

local function make_round(tool_name, raw_args, output)
  local response = {
    kind = 'response',
    blocks = { { block_kind = 'tool-call', tool_name = tool_name, raw_arguments = raw_args } },
  }
  local request = {
    kind = 'request',
    blocks = { { block_kind = 'tool-return', tool_name = tool_name, content = output, outcome = 'success' } },
  }
  return { response = response, request = request }
end

describe('agent.acp.LoopGuard:', function()
  it('nudges on the second identical round and stops on the fourth', function()
    local guard = LoopGuard()
    local response_result = make_round('shell', '{"command":"git status"}', 'clean')
    local r1, q1 = response_result.response, response_result.request

    eq(nil, guard:inspect(r1, q1))
    eq('nudge', guard:inspect(r1, q1).action)
    eq(nil, guard:inspect(r1, q1))
    eq('stop', guard:inspect(r1, q1).action)
  end)

  it('nudges on round 4 and stops on round 8 for varied slices on the same target', function()
    local guard = LoopGuard()
    local actions = {}

    for i = 1, 8 do
      local response_result = make_round(
        'shell',
        string.format('{"command":"sed -n \'1,%dp\' foo.lua | head -%d"}', 30 - i, 20 - i),
        'out ' .. i
      )
      local resp, req = response_result.response, response_result.request
      local verdict = guard:inspect(resp, req)
      actions[i] = verdict and verdict.action or 'none'
    end

    eq({ 'none', 'none', 'none', 'nudge', 'none', 'none', 'none', 'stop' }, actions)
  end)

  it('resets when the round has no tool returns', function()
    local guard = LoopGuard()
    local response_result = make_round('buffer_read', '{"path":"a.lua"}', 'text')
    local r1, q1 = response_result.response, response_result.request

    guard:inspect(r1, q1)
    eq(nil, guard:inspect(nil, { kind = 'request', blocks = {} }))
    eq(nil, guard:inspect(r1, q1))
  end)
end)
