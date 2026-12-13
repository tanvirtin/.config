local env = require('agent.testing.env')
local FakeModel = require('agent.models.FakeModel')
local errors = require('agent.errors')
local FallbackModel = require('agent.models.FallbackModel')
local PromptBlock = require('agent.messages.PromptBlock')
local ModelRequest = require('agent.messages.ModelRequest')

local eq = assert.are.same

local function request(text, frozen)
  return ModelRequest({ blocks = { PromptBlock({ content = text }, frozen) } }, frozen)
end

local function build_model(turns, frozen, script, name, leader)
  return FakeModel({
    name = name or 'model-0',
    turns = turns,
    script = script or { requests = 0 },
    leader = leader ~= false,
    env = frozen,
  })
end

describe('FakeModel:', function()
  it('answers the request number and repeats the last turn', function()
    local frozen = env.freeze()
    local fake = build_model({ { blocks = { { text = 'one' } } }, { blocks = { { text = 'two' } } } }, frozen)
    local texts = {}

    for index = 1, 3 do
      fake:begin()
      texts[index] = fake:request({ request('hi', frozen) }).blocks[1].content
    end

    eq({ 'one', 'two', 'two' }, texts)
  end)

  it('estimates usage from the whole history when the turn gives none', function()
    local frozen = env.freeze()
    local fake = build_model({ { blocks = { { text = 'hello world.' } } } }, frozen)

    fake:begin()

    local response = fake:request({ request('say hi', frozen) })

    eq(50 + 2, response.usage.input_tokens)
    eq(3, response.usage.output_tokens)
  end)

  it('uses the explicit usage of a turn', function()
    local frozen = env.freeze()
    local fake = build_model({ { blocks = { { text = 'x' } }, usage = { input = 7, output = 9 } } }, frozen)

    fake:begin()

    local response = fake:request({ request('hi', frozen) })

    eq({ 7, 9 }, { response.usage.input_tokens, response.usage.output_tokens })
  end)

  it('builds tool calls with compact JSON arguments and keeps string arguments as given', function()
    local frozen = env.freeze()
    local turn = {
      blocks = {
        { tool_call = { name = 't', args = { a = 1 }, id = 'c1' } },
        { tool_call = { name = 't', args = '{"a": 1, "b', id = 'c2' } },
      },
      finish_reason = 'length',
    }
    local fake = build_model({ turn }, frozen)

    fake:begin()

    local response = fake:request({ request('hi', frozen) })

    eq('{"a":1}', response.blocks[1].raw_arguments)
    eq('{"a": 1, "b', response.blocks[2].raw_arguments)
    eq('length', response.finish_reason)
  end)

  it('raises scripted provider errors', function()
    local frozen = env.freeze()
    local fake = build_model({ { raise = { kind = 'http', status = 503, body = 'down' } } }, frozen)

    fake:begin()

    local ok, err = pcall(fake.request, fake, { request('hi', frozen) })

    eq(false, ok)
    eq('ProviderRequestFailed', err.kind)
    eq('status_code: 503, model_name: model-0', err.message)
    eq('ProviderRequestFailed: status_code: 503, model_name: model-0, body: down', errors.describe(err))
  end)

  it('falls back and records the failed attempt', function()
    local frozen = env.freeze()
    local script = { requests = 0 }
    local primary = build_model({ { raise = { kind = 'rate_limit', status = 429 } } }, frozen, script)
    local second = build_model({ { blocks = { { text = 'ok' } } } }, frozen, script, 'model-1', false)
    local chain = FallbackModel({ primary, second }, frozen)

    chain:begin()

    local response = chain:request({ request('hi', frozen) })

    eq('model-1', response.model_name)
    eq('ProviderRateLimited: rate limited', response.failed_attempts[1].error)
  end)

  it('fails with every model when none answers', function()
    local frozen = env.freeze()
    local script = { requests = 0 }
    local failure = { { raise = { kind = 'connection' } } }
    local chain = FallbackModel(
      { build_model(failure, frozen, script), build_model(failure, frozen, script, 'model-1', false) },
      frozen
    )

    chain:begin()

    local ok, err = pcall(chain.request, chain, { request('hi', frozen) })

    eq(false, ok)
    eq('AllModelsFailed', err.kind)
    eq('all models failed (2)', err.message)
    eq(
      { 'model-0', 'model-1' },
      vim.tbl_map(function(attempt)
        return attempt.model_name
      end, err.failed_attempts)
    )
    eq('ProviderConnectionFailed: connection lost', err.failed_attempts[2].error)
  end)
end)
