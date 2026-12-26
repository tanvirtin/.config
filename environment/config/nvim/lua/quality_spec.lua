local quality = require('bench.quality')

describe('harness quality checks', function()
  local budgets = { redraw = { unit = 'ms', target = 1, limit = 2 } }

  it('computes nearest-rank percentiles without reordering samples', function()
    local samples = { 2, 4, 3, 1 }
    assert.are.equal(2, quality.get_median(samples))
    assert.are.equal(4, quality.get_percentile(samples, 0.95))
    assert.are.same({ 2, 4, 3, 1 }, samples)
    assert.has_error(function()
      quality.get_median({})
    end)
  end)

  it('warns above the goal and fails only above the limit', function()
    for _, case in ipairs({ { 1, 'PASS' }, { 2, 'WARN' }, { 2.01, 'FAIL' } }) do
      local passed_result = quality.evaluate(budgets, { redraw = case[1] })
      local passed, rows = passed_result.passed, passed_result.rows
      assert.are.equal(case[2] ~= 'FAIL', passed)
      assert.are.equal(case[2], rows[1]:sub(1, 4))
    end
  end)

  it('rejects missing and invalid measurements even if the other checks pass', function()
    local profile = { redraw = budgets.redraw, open = budgets.redraw }
    for _, value in ipairs({ false, -1, math.huge, 0 / 0, '1' }) do
      local passed = quality.evaluate(profile, { open = 1, redraw = value or nil }).passed
      assert.is_false(passed)
    end
  end)
end)
