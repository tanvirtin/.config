local quality = {}

function quality.get_percentile(values, fraction)
  assert(#values > 0 and fraction > 0 and fraction <= 1, 'expected samples and a percentile in (0, 1]')
  local sorted = {}
  for i, value in ipairs(values) do
    assert(value >= 0 and value < math.huge, 'invalid measurement')
    sorted[i] = value
  end
  table.sort(sorted)
  return sorted[math.ceil(#sorted * fraction)]
end

function quality.get_median(values)
  return quality.get_percentile(values, 0.5)
end

function quality.evaluate(budgets, measurements)
  local rows, passed = {}, true
  for name, policy in pairs(budgets) do
    local value = measurements[name]
    local valid = type(value) == 'number' and value >= 0 and value < math.huge
    local status = 'PASS'
    if not valid or value > policy.limit then
      status, passed = 'FAIL', false
    elseif policy.target and value > policy.target then
      status = 'WARN'
    end
    local actual = valid and string.format('%.3f', value) or 'missing/invalid'
    local target = policy.target and string.format('  goal %.3f', policy.target) or ''
    rows[#rows + 1] =
      string.format('%-4s %-24s %s %s  limit %.3f%s', status, name, actual, policy.unit, policy.limit, target)
  end
  assert(#rows > 0, 'empty quality profile')
  table.sort(rows)
  return { passed = passed, rows = rows }
end

function quality.check(budgets, measurements)
  local passed_result = quality.evaluate(budgets, measurements)
  local passed, rows = passed_result.passed, passed_result.rows
  io.stdout:write(table.concat(rows, '\n') .. '\n')
  return passed
end

return quality
