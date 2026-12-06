local fuzz = require('agent_ui.sim.fuzz')
local runner = require('agent_ui.sim.runner')

local eq = assert.are.same

local SEEDS = tonumber(os.getenv('SIM_SEEDS') or 200)

local SCENARIOS = {
  plain_turn = {
    { 'send', 'hello' },
    { 'expect', 'state', 'running' },
    { 'say', 'hi there' },
    { 'finish' },
    { 'expect', 'state', 'idle' },
    { 'expect', 'stops', 1 },
  },
  permission_then_finish = {
    { 'send', 'edit it' },
    { 'ask', 'Edit' },
    { 'expect', 'pending', 1 },
    { 'answer', 1, 'allow_once' },
    { 'expect', 'pending', 0 },
    { 'say', 'done' },
    { 'finish' },
    { 'expect', 'state', 'idle' },
  },
  rejected_permission = {
    { 'send', 'run it' },
    { 'ask', 'Bash' },
    { 'answer', 1, 'reject_once' },
    { 'finish' },
    { 'expect', 'state', 'idle' },
  },
  time_passes_mid_turn = {
    { 'send', 'slow one' },
    { 'advance', 5000 },
    { 'expect', 'state', 'running' },
    { 'say', 'finally' },
    { 'finish' },
    { 'expect', 'state', 'idle' },
  },
  crash_mid_turn = {
    { 'send', 'go' },
    { 'say', 'working' },
    { 'crash' },
    { 'expect', 'state', 'closed' },
  },
  two_turns = {
    { 'send', 'one' },
    { 'finish' },
    { 'send', 'two' },
    { 'say', 'ok' },
    { 'finish' },
    { 'expect', 'stops', 2 },
  },
}

local function names()
  local out = vim.tbl_keys(SCENARIOS)

  table.sort(out)

  return out
end

local function report(label, result)
  local failure = result.failure

  return failure and string.format('%s [%s] step %d: %s', label, result.driver, failure.step, failure.reason) or nil
end

describe('agent_ui.sim:', function()
  describe('scenarios', function()
    for _, name in ipairs(names()) do
      it(name .. ' holds on the ACP wire and on typed events', function()
        for _, result in ipairs(runner.all(SCENARIOS[name])) do
          eq(nil, report(name, result))
        end
      end)

      it(name .. ' reads the same on both boundaries', function()
        local results = runner.all(SCENARIOS[name])

        eq(results[1].projection, results[2].projection)
      end)
    end
  end)

  describe('fuzz', function()
    it('keeps every invariant across ' .. SEEDS .. ' seeded runs on both boundaries', function()
      for seed = 1, SEEDS do
        local steps = fuzz.steps(seed, 40)
        local results = runner.all(steps)
        local broken = report('seed ' .. seed, results[1]) or report('seed ' .. seed, results[2])

        if broken then error(broken .. '\n' .. fuzz.dump(steps), 0) end

        eq(
          results[1].projection,
          results[2].projection,
          'seed ' .. seed .. ' diverged between boundaries\n' .. fuzz.dump(steps)
        )
      end
    end)

    it('is deterministic for a seed', function()
      eq(fuzz.steps(7, 40), fuzz.steps(7, 40))
    end)
  end)
end)
