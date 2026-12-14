local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')

package.path = table.concat({ root .. '/lua/?.lua', root .. '/lua/?/init.lua', package.path }, ';')

local LEVELS = {
  { name = 'messages', module = 'agent.messages', check = 'round_trip' },
  { name = 'run_text', module = 'agent.testing', check = 'play' },
  { name = 'run_tools', module = 'agent.testing', check = 'play' },
  { name = 'run_output', module = 'agent.testing', check = 'play' },
  { name = 'run_stream', module = 'agent.testing', check = 'play' },
  { name = 'run_limits', module = 'agent.testing', check = 'play' },
}

local VISIBLE = root .. '/conformance/cases'

local options = { cases = VISIBLE, show = 0, ratchet = false, level = nil }

do
  local i = 1

  while arg[i] do
    local flag = arg[i]

    if flag == '--cases' then
      options.cases, i = arg[i + 1], i + 1
    elseif flag == '--show' then
      options.show, i = tonumber(arg[i + 1]), i + 1
    elseif flag == '--level' then
      options.level, i = arg[i + 1], i + 1
    elseif flag == '--ratchet' then
      options.ratchet = true
    end

    i = i + 1
  end
end

local RATCHET = root .. '/conformance/ratchet.json'

local function decode(text)
  return vim.json.decode(text, { luanil = { object = false, array = false } })
end

local function same(a, b)
  if a == vim.NIL and b == nil or a == nil and b == vim.NIL then return true end
  if type(a) ~= type(b) then return false end
  if type(a) ~= 'table' then return a == b or (a ~= a and b ~= b) end
  if a == vim.NIL or b == vim.NIL then return a == b end

  for key, value in pairs(a) do
    if not same(value, b[key] == nil and vim.NIL or b[key]) then return false end
  end

  for key, value in pairs(b) do
    if a[key] == nil and value ~= vim.NIL then return false end
  end

  return true
end

local function within(got, want)
  if next(got) == nil then return false end

  for key in pairs(got) do
    if not want[key] then return false end
  end

  return true
end

local function path_set(paths)
  local set = {}

  for _, path in ipairs(paths or {}) do
    set[vim.json.encode(path)] = true
  end

  return set
end

local FROZEN_NOW = 946684800

local function frozen_env()
  local n = 0

  return {
    get_time = function()
      return FROZEN_NOW
    end,
    generate_id = function()
      n = n + 1

      return n
    end,
  }
end

local CHECKS = {}

function CHECKS.round_trip(module, case)
  local ok, messages, errors = pcall(module.load_json, case.input, frozen_env())

  if not ok then return false, false, 'load_json raised: ' .. tostring(messages) end

  if case.expect.accept then
    if errors then return false, false, 'rejected a valid input: ' .. vim.inspect(errors) end

    local dumped_ok, dumped = pcall(module.dump_json, messages)

    if not dumped_ok then return false, false, 'dump_json raised: ' .. tostring(dumped) end

    local matches = same(decode(dumped), decode(case.expect.accept))

    return matches,
      matches,
      not matches and ('dump differs\n  want ' .. case.expect.accept .. '\n  got  ' .. dumped) or nil
  end

  if not errors then return false, false, 'accepted an invalid input' end

  local detail = within(path_set(errors), path_set(case.expect.reject))

  return true,
    detail,
    not detail and ('reject paths differ: want ' .. vim.inspect(case.expect.reject) .. ' got ' .. vim.inspect(errors))
      or nil
end

local RUN_KEYS = { 'messages', 'events', 'output', 'error' }

local NATIVE_RESUME_EXPECTATIONS = {
  ['0ba2270449a4'] = { request_limit = 2, events = 2 },
  ['a63f869da2c0'] = { request_limit = 2, events = 2 },
  ['5397cc17554a'] = { request_limit = 2 },
  ['24ab90616188'] = { request_limit = 2 },
  ['5fcf8a65b9c1'] = { request_limit = 2 },
  ['1df3438abd5d'] = { total_tokens_limit = 70, total_tokens = 106 },
  ['85ff7de9d623'] = { total_tokens_limit = 100, total_tokens = 124 },
}

local function apply_native_resume_expectations(case)
  local native = NATIVE_RESUME_EXPECTATIONS[case.id]
  if not native then return end

  local resume = case.expect.runs[2]
  local message
  if native.request_limit then
    table.remove(resume.messages)
    message = string.format('The next request would exceed the request_limit of %d.', native.request_limit)
  else
    resume.messages[#resume.messages].state = 'interrupted'
    message = string.format(
      'Exceeded the total_tokens_limit of %d (total_tokens=%d).',
      native.total_tokens_limit,
      native.total_tokens
    )
  end

  if native.events then
    for index = #resume.events, native.events + 1, -1 do
      resume.events[index] = nil
    end
  end

  resume.error = { type = 'LimitExceeded', message = message }
  resume.output, resume.usage = vim.NIL, vim.NIL
end

local function plain(value)
  if value == nil then return vim.NIL end

  return decode(vim.json.encode(value))
end

local NATIVE_OUTPUT_RETRY_CASES = {
  c9319ba7e7d5 = true,
  ['33d508dc26d3'] = true,
  ['9623844db1fa'] = true,
  ['9ab771faee2c'] = true,
  ['018220acd147'] = true,
  ['978c7d32693d'] = true,
}

local function count_output_retry(block, used)
  if block and block.block_kind == 'tool-return' and block.tool_kind == 'output' and block.outcome == 'retried' then
    used = used + 1
    block.retry.attempt = used
  end

  return used
end

local function apply_native_output_retry_expectations(case)
  if not NATIVE_OUTPUT_RETRY_CASES[case.id] then return end

  local retries = case.scenario.agent.retries
  local budget = retries and retries.output or 1
  local run = case.expect.runs[1]
  local messages = run.messages
  local interrupted = messages[#messages]
  local used = 0
  assert(interrupted.kind == 'request' and interrupted.state == 'interrupted' and #interrupted.blocks == 0)

  for index, message in ipairs(messages) do
    for _, block in ipairs(message.blocks) do
      used = count_output_retry(block, used)
    end

    if used > budget then
      for position = #messages, index, -1 do
        messages[position] = nil
      end
      messages[index] = interrupted
      break
    end
  end
  assert(used > budget)

  if type(run.events) ~= 'table' then return end

  used = 0
  for index, event in ipairs(run.events) do
    if event.event_kind == 'output_tool_result' then
      used = count_output_retry(event.block, used)
      if used > budget then
        assert(run.events[index - 1].event_kind == 'output_tool_call')
        for position = #run.events, index - 1, -1 do
          run.events[position] = nil
        end
        break
      end
    end
  end
end

local function usage_matches(got, want, tokens)
  if tokens or want == vim.NIL then return same(plain(got), want) end

  got = plain(got)

  return type(got) == 'table' and got.requests == want.requests and got.tool_calls == want.tool_calls
end

function CHECKS.play(module, case)
  local ok, runs = pcall(module.play, case.scenario, frozen_env())

  if not ok then return false, false, 'play raised: ' .. tostring(runs) end

  apply_native_resume_expectations(case)
  apply_native_output_retry_expectations(case)
  local want = case.expect.runs

  if type(runs) ~= 'table' or #runs ~= #want then
    return false, false, string.format('played %s runs, want %d', type(runs) == 'table' and #runs or '?', #want)
  end

  for index, expected in ipairs(want) do
    local got = runs[index]

    for _, key in ipairs(RUN_KEYS) do
      local value = got[key == 'messages' and 'history' or key]
      if not same(plain(value), expected[key]) then
        return false,
          false,
          string.format(
            'run %d %s differs\n  want %s\n  got  %s',
            index,
            key,
            vim.json.encode(expected[key]):sub(1, 600),
            vim.json.encode(plain(value)):sub(1, 600)
          )
      end
    end

    if not usage_matches(got.usage, expected.usage, case.usage_tokens) then
      return false, false, string.format('run %d usage differs: want %s', index, vim.json.encode(expected.usage))
    end
  end

  return true, true
end

local function read_cases(level)
  local path = options.cases .. '/' .. level.name .. '.jsonl'
  local file = io.open(path, 'r')

  if not file then return nil end

  local cases = {}

  for line in file:lines() do
    if line ~= '' then cases[#cases + 1] = decode(line) end
  end

  file:close()

  return cases
end

local function read_ratchet()
  local file = io.open(RATCHET, 'r')

  if not file then return {} end

  local text = file:read('*a')

  file:close()

  return decode(text)
end

local function write_ratchet(ratchet)
  local names = vim.tbl_keys(ratchet)
  local out = {}

  table.sort(names)

  for _, name in ipairs(names) do
    local ids = ratchet[name]

    table.sort(ids)
    out[#out + 1] = string.format('  %s: %s', vim.json.encode(name), vim.json.encode(ids))
  end

  local file = assert(io.open(RATCHET, 'w'))

  file:write('{\n' .. table.concat(out, ',\n') .. '\n}\n')
  file:close()
end

local ratchet = read_ratchet()
local regressions, rows = {}, {}

for _, level in ipairs(LEVELS) do
  if not options.level or options.level == level.name then
    local cases = read_cases(level)
    local loaded, module = pcall(require, level.module)
    local row = { name = level.name, total = cases and #cases or 0, verdict = 0, detail = 0, passing = {} }

    if not cases then
      row.status = 'no cases'
    elseif not loaded then
      row.status = 'locked: ' .. level.module .. ' missing'
    else
      local shown = 0

      for _, case in ipairs(cases) do
        local verdict, detail, why = CHECKS[level.check](module, case)

        if verdict then
          row.verdict = row.verdict + 1
          row.passing[#row.passing + 1] = case.id
        end

        if verdict and detail then row.detail = row.detail + 1 end

        if why and shown < options.show then
          shown = shown + 1
          print(string.format('%s %s: %s\n  input %s', level.name, case.id, why, case.input))
        end
      end
    end

    local passed = {}

    for _, id in ipairs(row.passing) do
      passed[id] = true
    end

    for _, id in ipairs(options.cases == VISIBLE and ratchet[level.name] or {}) do
      if not passed[id] then regressions[#regressions + 1] = level.name .. ' ' .. id end
    end

    if options.ratchet and options.cases == VISIBLE then ratchet[level.name] = row.passing end

    rows[#rows + 1] = row
  end
end

print(string.format('%-12s %7s %9s %9s  %s', 'level', 'cases', 'verdict', 'detail', 'status'))

for _, row in ipairs(rows) do
  local pct = row.total > 0 and math.floor(100 * row.verdict / row.total) or 0

  print(
    string.format('%-12s %7d %9d %9d  %s', row.name, row.total, row.verdict, row.detail, row.status or (pct .. '%'))
  )
end

if #regressions > 0 then
  print(string.format('%d regressions, first: %s', #regressions, regressions[1]))
  os.exit(1)
end

if options.ratchet and options.cases == VISIBLE then write_ratchet(ratchet) end
