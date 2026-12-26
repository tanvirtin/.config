local env = require('agent.testing.env')
local Agent = require('agent.Agent')
local async = require('core.async')
local providers = require('agent.providers')
local FallbackModel = require('agent.models.FallbackModel')
local VirtualScheduler = require('agent.testing.VirtualScheduler')

local eq = assert.are.same

local function build_target(scheduler, name, answers, requests)
  return providers.build_model({
    provider = 'ollama',
    model = name,
    retry = { max_attempts = 2, initial_delay = 1, max_delay = 4, scheduler = scheduler, env = env.freeze() },
    transport = {
      stream = function(_, request, on_line)
        requests[#requests + 1] = {
          at = scheduler:get_time(),
          model = name,
          body = vim.json.decode(request.body),
        }
        local answer = assert(table.remove(answers, 1), 'unexpected request to ' .. name)
        if answer.text then on_line(vim.json.encode({ choices = { { delta = { content = answer.text } } } })) end
        return { code = 0, status = answer.status or 200, headers = answer.headers }
      end,
    },
  }).model
end

local function run(scheduler, model, options, settings)
  local agent = Agent({ model = model, scheduler = scheduler, env = env.freeze(), settings = settings })
  local task = async.task(function()
    return agent:run('hello', options)
  end)
  scheduler:drive(task)
  local ok, result = task:pwait(0)
  assert.is_true(ok, tostring(result))
  return result
end

describe('models.RetryModel:', function()
  it('retries the same request after the server delay and records one logical request', function()
    local scheduler = VirtualScheduler()
    local requests = {}
    local model = build_target(scheduler, 'primary', {
      { status = 429, headers = { ['retry-after-ms'] = '2500' } },
      { text = 'answered' },
    }, requests)

    local result = run(scheduler, model)

    eq('answered', result.output.value)
    eq(1, result.usage.requests)
    eq(2, #requests)
    eq(0, requests[1].at)
    eq(2.5, requests[2].at)
    eq(requests[1].body, requests[2].body)
    local failures = result.history[2].failed_attempts
    eq(1, #failures)
    eq({ 'primary', 'ollama' }, { failures[1].model_name, failures[1].provider_name })
    eq('retry', failures[1].kind)
    eq('ProviderRateLimited: rate limited', failures[1].error)
    eq(2.5, failures[1].retry_after)
    assert.is_number(failures[1].duration)
    eq(false, scheduler:advance())
  end)

  it('keeps retry and fallback attempts in chronological order', function()
    local scheduler = VirtualScheduler()
    local requests = {}
    local primary = build_target(scheduler, 'primary', { { status = 503 }, { status = 503 } }, requests)
    local backup = build_target(scheduler, 'backup', { { status = 502 }, { text = 'backup answered' } }, requests)

    local result = run(scheduler, FallbackModel({ primary, backup }, env.freeze()))

    eq('backup answered', result.output.value)
    eq(1, result.usage.requests)
    eq(
      { 'primary@0', 'primary@1', 'backup@1', 'backup@2' },
      vim.tbl_map(function(request)
        return request.model .. '@' .. request.at
      end, requests)
    )
    eq(
      { 'ollama/primary:retry', 'ollama/primary:fallback', 'ollama/backup:retry' },
      vim.tbl_map(function(failure)
        return failure.provider_name .. '/' .. failure.model_name .. ':' .. failure.kind
      end, result.history[2].failed_attempts)
    )
    for _, failure in ipairs(result.history[2].failed_attempts) do
      assert.is_number(failure.duration)
    end
  end)

  for _, case in ipairs({
    { name = 'authentication failure', status = 401 },
    { name = 'server veto', status = 503, headers = { ['x-should-retry'] = 'false' } },
    { name = 'server delay above maximum', status = 429, headers = { ['retry-after'] = '5' } },
  }) do
    it('does not schedule another attempt after ' .. case.name, function()
      local scheduler = VirtualScheduler()
      local requests = {}
      local model = build_target(scheduler, 'primary', { { status = case.status, headers = case.headers } }, requests)

      local result = run(scheduler, model)

      eq(case.status == 429 and 'ProviderRateLimited' or 'ProviderRequestFailed', result.error.kind)
      eq(1, #requests)
      eq(0, scheduler.now)
      eq(false, scheduler:advance())
    end)
  end

  it('returns the last provider error with the exhausted retry history', function()
    local scheduler = VirtualScheduler()
    local requests = {}
    local model = build_target(scheduler, 'primary', { { status = 503 }, { status = 502 } }, requests)

    local result = run(scheduler, model)

    eq('ProviderRequestFailed', result.error.kind)
    eq('status_code: 502, model_name: primary', result.error.message)
    eq(1, #result.error.failed_attempts)
    eq('retry', result.error.failed_attempts[1].kind)
    assert.truthy(result.error.failed_attempts[1].error:find('status_code: 503', 1, true))
    eq(2, #requests)
    eq(false, scheduler:advance())
  end)

  it('returns the provider error when the next retry cannot fit before the deadline', function()
    local scheduler = VirtualScheduler()
    local requests = {}
    local model = build_target(scheduler, 'primary', { { status = 503 } }, requests)

    local result = run(scheduler, model, { timeout = 0.5 })

    eq('ProviderRequestFailed', result.error.kind)
    eq(1, #requests)
    eq(0, scheduler.now)
    eq(false, scheduler:advance())
  end)

  it('does not replay a response that already emitted blocks', function()
    local scheduler = VirtualScheduler()
    local requests, events = {}, {}
    local primary = build_target(scheduler, 'primary', { { status = 503, text = 'partial' } }, requests)
    local backup = build_target(scheduler, 'backup', {}, requests)

    local result = run(scheduler, FallbackModel({ primary, backup }, env.freeze()), {
      on_event = function(event)
        events[#events + 1] = event.event_kind
      end,
    })

    eq('ProviderRequestFailed', result.error.kind)
    eq(1, #requests)
    eq({ 'block_started', 'output_candidate_started' }, events)
    eq('interrupted', result.history[2].state)
    eq('partial', result.history[2].blocks[1].content)
    eq(false, scheduler:advance())
  end)

  it('forwards primary model metadata through FallbackModel and RetryModel', function()
    local scheduler = VirtualScheduler()
    local primary = build_target(scheduler, 'primary', {}, {})
    local backup = build_target(scheduler, 'backup', {}, {})
    local fallback = FallbackModel({ primary, backup }, env.freeze())

    eq(primary:get_model_name(), fallback:get_model_name())
    eq(primary:get_provider_name(), fallback:get_provider_name())
    eq(primary:is_local(), fallback:is_local())
    eq(primary:get_context_window(), fallback:get_context_window())
    eq(primary:get_endpoint_key(), fallback:get_endpoint_key())
  end)

  it('does not replay a response already shown by the text callback', function()
    local scheduler = VirtualScheduler()
    local requests, chunks = {}, {}
    local primary = build_target(scheduler, 'primary', { { status = 503, text = 'partial' } }, requests)
    local backup = build_target(scheduler, 'backup', {}, requests)

    local result = run(scheduler, FallbackModel({ primary, backup }, env.freeze()), nil, {
      on_delta = function(text)
        chunks[#chunks + 1] = text
      end,
    })

    eq('ProviderRequestFailed', result.error.kind)
    eq(1, #requests)
    eq({ 'partial' }, chunks)
    eq('interrupted', result.history[2].state)
    eq('partial', result.history[2].blocks[1].content)
    eq(false, scheduler:advance())
  end)
end)
