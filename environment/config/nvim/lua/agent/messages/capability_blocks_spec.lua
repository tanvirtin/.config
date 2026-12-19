local object = require('core.utils.object')
local messages = require('agent.messages')

local eq = assert.are.same

local function request(block)
  return vim.json.encode({ { kind = 'request', blocks = { block } } })
end

local function encode_response(block)
  return vim.json.encode({ { kind = 'response', blocks = { block } } })
end

local function build_env()
  local n = 0

  return {
    get_time = function()
      return 946684800
    end,
    generate_id = function()
      n = n + 1

      return n
    end,
  }
end

local function build_capability(overrides)
  return object.extend({
    block_kind = 'capability',
    source = { source_kind = 'operator' },
    rendering = { voice = 'data', tag = 'notes' },
    content = 'hello',
  }, overrides or {})
end

local function dump_block(text)
  local history = assert(messages.load_json(text, build_env()))

  return messages.dump(history)[1].blocks[1]
end

describe('agent.messages capability block:', function()
  it('fills the record id, timestamp and scope and drops unknown fields', function()
    local dumped = dump_block(request(build_capability({ task_id = 't1' })))

    eq('rec_00000000000000000000000000000001', dumped.record_id)
    eq('2000-01-01T00:00:00Z', dumped.timestamp)
    eq('conversation', dumped.scope)
    eq(nil, dumped.task_id)
  end)

  it('rejects an instruction that names a tag, and data without a valid tag', function()
    assert.is_nil(
      messages.load_json(request(build_capability({ rendering = { voice = 'instruction', tag = 'notes' } })))
    )
    assert.is_nil(messages.load_json(request(build_capability({ rendering = { voice = 'data' } }))))
    assert.is_nil(messages.load_json(request(build_capability({ rendering = { voice = 'data', tag = 'system' } }))))
  end)

  it('rejects request scope on data and non-text instruction content', function()
    assert.is_nil(messages.load_json(request(build_capability({ scope = 'request' }))))
    local instruction = { voice = 'instruction' }

    assert.is_nil(messages.load_json(request(build_capability({ rendering = instruction, kind = 'a', content = {} }))))
    assert.is_not_nil(messages.load_json(request(build_capability({ rendering = instruction, kind = 'a' }))))
  end)

  it('rejects a block failing its check at the root', function()
    local _, errors = messages.load_json(request(build_capability({ scope = 'request' })))

    eq({ {} }, errors)
  end)

  it('fills the rendering of a registered kind and omits the payload slot', function()
    local block = build_capability({ kind = 'agent.capability_content' })

    block.rendering = nil

    local dumped = dump_block(request(block))

    eq('capability_content', dumped.rendering.tag)
    eq(nil, dumped.data)
  end)

  it('loads every source kind', function()
    local sources = {
      { source_kind = 'workspace', path = 'a', authority = 'user' },
      { source_kind = 'tool-result', tool_name = 't', tool_call_id = 'c' },
      { source_kind = 'operator' },
      { source_kind = 'user' },
      { source_kind = 'model', author = 'judge' },
      { source_kind = 'imported', harness = 'h' },
      { source_kind = 'capability', capability_id = 'c', authority = 'none' },
    }

    for _, source in ipairs(sources) do
      eq(
        source,
        dump_block(request(build_capability({ source = source, capability_id = source.capability_id }))).source
      )
    end
  end)
end)

describe('agent.messages compaction block:', function()
  it('accepts provider fields in a response and dumps defaults', function()
    local dumped = dump_block(encode_response({ block_kind = 'compaction', id = 'x', provider_name = 'p' }))

    eq('x', dumped.id)
    eq('p', dumped.provider_name)
  end)

  it('rejects provider fields in a request at the message', function()
    local _, errors = messages.load_json(request({ block_kind = 'compaction', id = 'x' }))

    eq({ { 0 } }, errors)
    assert.is_not_nil(messages.load_json(request({ block_kind = 'compaction', content = 'summary' })))
  end)
end)
