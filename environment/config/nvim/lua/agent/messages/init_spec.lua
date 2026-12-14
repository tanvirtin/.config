local messages = require('agent.messages')

local eq = assert.are.same

local function request(block)
  return vim.json.encode({ { kind = 'request', blocks = { block } } })
end

local function encode_response(block, extra)
  return vim.json.encode({ vim.tbl_extend('force', { kind = 'response', blocks = { block } }, extra or {}) })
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

local function load_block(text)
  local loaded = assert(messages.load_json(text, build_env()))

  return messages.dump(loaded)[1].blocks[1]
end

local function build_capability(overrides)
  return vim.tbl_extend('force', {
    block_kind = 'capability',
    source = { source_kind = 'user' },
    content = 'x',
    kind = 'my.thing',
    rendering = { voice = 'data', tag = 'thing' },
  }, overrides or {})
end

describe('agent.messages envelope:', function()
  it('loads an empty history and dumps it back', function()
    eq('[]', messages.dump_json(assert(messages.load_json('[]'))))
  end)

  it('rejects text that is not json, and json that is not a list', function()
    eq({ {} }, select(2, messages.load_json('{')))
    eq({ {} }, select(2, messages.load_json('{}')))
  end)

  it('rejects a message without a known kind at that message', function()
    eq({ { 1 } }, select(2, messages.load_json('[{"kind":"request","blocks":[]},{"blocks":[]}]')))
  end)

  it('fills the request envelope defaults and leaves out what is empty', function()
    local dumped = messages.dump(assert(messages.load_json('[{"kind":"request","blocks":[]}]')))[1]

    eq({ blocks = {}, kind = 'request', state = 'complete' }, dumped)
  end)

  it('fills the response envelope defaults, including a zeroed usage', function()
    local dumped = messages.dump(assert(messages.load_json('[{"kind":"response","blocks":[]}]'), build_env()))[1]

    eq(0, dumped.usage.input_tokens)
    eq({}, vim.tbl_keys(dumped.usage.details))
    eq('complete', dumped.state)
    assert.is_nil(dumped.usage.cost)
    assert.is_nil(dumped.usage.unmeasured_requests)
    assert.is_string(dumped.timestamp)
  end)

  it('ignores and never dumps unknown usage keys, and keeps a cost as a plain number', function()
    local text = encode_response(
      { block_kind = 'text', content = 'a' },
      { usage = { custom = 3, total_tokens = 9, request_tokens = 4, cost = 0.25, unmeasured_requests = 2 } }
    )
    local dumped = messages.dump(assert(messages.load_json(text)))[1].usage

    eq({ 0.25, 2, 0 }, { dumped.cost, dumped.unmeasured_requests, dumped.input_tokens })
    assert.is_nil(dumped.custom)
    assert.is_nil(dumped.total_tokens)
  end)

  it('does not know the old names for provider details and response id', function()
    local text = encode_response(
      { block_kind = 'text', content = 'a' },
      { vendor_details = { a = 1 }, vendor_id = 'r' }
    )
    local dumped = messages.dump(assert(messages.load_json(text)))[1]

    eq({ nil, nil }, { dumped.provider_details, dumped.provider_response_id })
    assert.is_nil(dumped.vendor_details)
  end)

  it('reports a bad envelope field and a bad block together, each at its own path', function()
    local text = encode_response({ block_kind = 'text', content = 1 }, { duration = 'soon' })
    local _, errors = messages.load_json(text)

    table.sort(errors, function(a, b)
      return #a < #b
    end)
    eq({ { 0, 'duration' }, { 0, 'blocks', 0, 'content' } }, errors)
  end)

  it('loads a minimal block of every kind in its own direction only', function()
    local requests = {
      { block_kind = 'prompt', content = 'a' },
      { block_kind = 'system-prompt', content = 'a' },
      { block_kind = 'tool-return', tool_name = 't', content = 'a' },
      { block_kind = 'retry-feedback', content = 'a', retry = { cause = 'no_output' } },
      { block_kind = 'speech', speaker = 'user' },
      { block_kind = 'tool-search-return', content = { discovered_tools = {} } },
      { block_kind = 'capability-load-return', content = vim.empty_dict() },
      build_capability(),
      { block_kind = 'compaction' },
      { block_kind = 'instruction-baseline', instructions = {} },
      { block_kind = 'instruction-delta', id = vim.NIL, content = vim.NIL },
      { block_kind = 'capability-load-delta' },
      { block_kind = 'tool-availability-delta' },
      { block_kind = 'model-settings-delta', settings = vim.empty_dict() },
    }
    local responses = {
      { block_kind = 'text', content = 'a' },
      { block_kind = 'thinking', content = 'a' },
      { block_kind = 'tool-call', tool_name = 't' },
      { block_kind = 'native-tool-call', tool_name = 't' },
      { block_kind = 'tool-search-call' },
      { block_kind = 'native-tool-return', tool_name = 't', content = 'a' },
      { block_kind = 'native-tool-search-return', content = { discovered_tools = {} } },
      { block_kind = 'native-tool-search-call' },
      { block_kind = 'capability-load-call', args = { id = 'c' } },
      { block_kind = 'speech', speaker = 'assistant' },
      { block_kind = 'file', content = { data = '', media_type = 'text/plain' } },
      { block_kind = 'compaction' },
    }

    for _, block in ipairs(requests) do
      assert.is_not_nil(messages.load_json(request(block)), block.block_kind)
    end

    for _, block in ipairs(responses) do
      assert.is_not_nil(messages.load_json(encode_response(block)), block.block_kind)
    end

    for _, block in ipairs({ requests[1], requests[3], requests[8] }) do
      assert.is_nil(messages.load_json(encode_response(block)), block.block_kind)
    end

    for _, block in ipairs({ responses[1], responses[3], responses[11] }) do
      assert.is_nil(messages.load_json(request(block)), block.block_kind)
    end
  end)

  it('rejects an assistant speech block in a request and a user one in a response, at the message', function()
    eq({ { 0 } }, select(2, messages.load_json(request({ block_kind = 'speech', speaker = 'assistant' }))))
    eq({ { 0 } }, select(2, messages.load_json(encode_response({ block_kind = 'speech', speaker = 'user' }))))
    assert.is_not_nil(messages.load_json(request({ block_kind = 'speech', speaker = 'user' })))
  end)

  it('rejects a request compaction that names a provider, at the message', function()
    for _, extra in ipairs({ { provider_name = 'p' }, { id = 'i' }, { provider_details = vim.empty_dict() } }) do
      eq(
        { { 0 } },
        select(2, messages.load_json(request(vim.tbl_extend('force', { block_kind = 'compaction' }, extra))))
      )
    end

    assert.is_not_nil(messages.load_json(request({ block_kind = 'compaction', content = 'summary' })))
    assert.is_not_nil(messages.load_json(encode_response({ block_kind = 'compaction', provider_name = 'p' })))
  end)
end)

describe('agent.messages capability load delta:', function()
  it('round trips loaded names and call IDs and discards unknown fields', function()
    for _, fields in ipairs({
      { loaded = {}, tool_call_id = vim.NIL },
      { loaded = { 'null', '🙂' }, tool_call_id = [[quote"back\slash]] },
    }) do
      local block = vim.tbl_extend('force', fields, { block_kind = 'capability-load-delta', unexpected_field = 1 })
      local history = assert(messages.load_json(request(block), build_env()))
      local expected = { block_kind = block.block_kind, loaded = fields.loaded }
      if fields.tool_call_id ~= vim.NIL then expected.tool_call_id = fields.tool_call_id end

      eq(
        { { kind = 'request', state = 'complete', blocks = { expected } } },
        vim.json.decode(messages.dump_json(history))
      )
    end
  end)

  for field, invalid in pairs({
    loaded = { 1, vim.NIL, vim.empty_dict(), 'x', true },
    tool_call_id = { 1, {}, vim.empty_dict(), true },
  }) do
    it('reports invalid ' .. field .. ' at the field path', function()
      for _, value in ipairs(invalid) do
        local _, errors = messages.load_json(request({ block_kind = 'capability-load-delta', [field] = value }))
        eq({ { 0, 'blocks', 0, field } }, errors)
      end
    end)
  end
end)

describe('agent.messages scalars:', function()
  it('takes timestamps as full iso datetimes and dumps them in utc', function()
    local blocks = {
      { block_kind = 'prompt', content = 'a', timestamp = '2026-12-06T10:00:00+05:30' },
      { block_kind = 'system-prompt', content = 'a', timestamp = '2026-12-06T10:00:00+05:30' },
      { block_kind = 'tool-return', tool_name = 't', content = 'a', timestamp = '2026-12-06T10:00:00+05:30' },
      build_capability({ timestamp = '2026-12-06T10:00:00+05:30' }),
    }

    for _, block in ipairs(blocks) do
      eq('2026-12-06T04:30:00Z', load_block(request(block)).timestamp)
    end

    eq(
      '2026-12-06T10:00:00.500000Z',
      load_block(request({ block_kind = 'prompt', content = 'a', timestamp = '2026-12-06T10:00:00.5Z' })).timestamp
    )
  end)

  it('rejects a timestamp that is a date, naive or a number, at the field', function()
    for _, stamp in ipairs({ '2026-12-06', '2026-12-06T00:00:00', 0, '1700000000', true }) do
      local _, errors = messages.load_json(request({ block_kind = 'prompt', content = 'a', timestamp = stamp }))

      eq({ { 0, 'blocks', 0, 'timestamp' } }, errors)
    end
  end)

  it('takes durations as iso text only', function()
    local function load_duration(value)
      return messages.load_json(encode_response({ block_kind = 'text', content = 'a' }, { duration = value }))
    end

    assert.is_not_nil(load_duration('PT1.5S'))
    assert.is_nil(load_duration(1.5))
    assert.is_nil(load_duration('00:00:01'))
  end)

  it('takes no lax scalars', function()
    local function load_usage(counter)
      return messages.load_json(
        encode_response({ block_kind = 'text', content = 'a' }, { usage = { input_tokens = counter } })
      )
    end

    assert.is_not_nil(load_usage(3))
    assert.is_nil(load_usage('3'))
    assert.is_nil(load_usage(true))
    assert.is_nil(load_usage(1.5))
  end)

  it('takes binary data in either base64 alphabet and dumps the padded standard one', function()
    local function load_audio(data)
      return load_block(
        request({ block_kind = 'speech', speaker = 'user', audio = { data = data, media_type = 'a/b' } })
      )
    end

    eq('aGVsbG8/Pg==', load_audio('aGVsbG8_Pg==').audio.data)
    eq('aGVsbG8/Pg==', load_audio('aGVsbG8/Pg==').audio.data)
  end)
end)

describe('agent.messages blocks:', function()
  it('rejects a block with no block_kind or an unknown one at the block', function()
    eq({ { 0, 'blocks', 0 } }, select(2, messages.load_json(request({ content = 'a' }))))
    eq({ { 0, 'blocks', 0 } }, select(2, messages.load_json(request({ block_kind = 'nope' }))))
  end)

  it('does not accept a response block in a request or the reverse', function()
    assert.is_nil(messages.load_json(request({ block_kind = 'text', content = 'a' })))
    assert.is_nil(messages.load_json(encode_response({ block_kind = 'prompt', content = 'a' })))
  end)

  it('dumps a prompt with its user source and a given timestamp', function()
    local dumped = load_block(request({ block_kind = 'prompt', content = 'hi', timestamp = '2026-12-06T10:00:00Z' }))

    eq(
      { block_kind = 'prompt', content = 'hi', timestamp = '2026-12-06T10:00:00Z', source = { source_kind = 'user' } },
      dumped
    )
  end)

  it('accepts a prompt made of mixed content and rejects an item without a kind', function()
    local dumped = load_block(request({ block_kind = 'prompt', content = { 'a', { kind = 'cache-point' } } }))
    local _, errors = messages.load_json(request({ block_kind = 'prompt', content = { 'a', { url = 'x' } } }))

    eq({ 'a', { kind = 'cache-point', ttl = '5m' } }, dumped.content)
    eq({ { 0, 'blocks', 0, 'content', 1 } }, errors)
  end)

  it('rejects prompt content that is neither text nor a list of content', function()
    local _, errors = messages.load_json(request({ block_kind = 'prompt', content = 5 }))

    eq({ { 0, 'blocks', 0, 'content' } }, errors)
  end)

  it('dumps a system prompt with its scope and nothing hidden', function()
    local dumped = load_block(request({ block_kind = 'system-prompt', content = 's' }))

    eq({ 'conversation', '2000-01-01T00:00:00Z' }, { dumped.scope, dumped.timestamp })
    assert.is_nil(dumped.dynamic_ref)
    assert.is_nil(dumped.source)
  end)

  it('rejects a system prompt with an unknown scope or a non object metadata', function()
    local _, scope = messages.load_json(request({ block_kind = 'system-prompt', content = 's', scope = 'x' }))
    local _, metadata = messages.load_json(request({ block_kind = 'system-prompt', content = 's', metadata = true }))

    eq({ { 0, 'blocks', 0, 'scope' } }, scope)
    eq({ { 0, 'blocks', 0, 'metadata' } }, metadata)
  end)

  it('dumps a tool return with generated id, no digests, and its content as given', function()
    local structured = load_block(request({ block_kind = 'tool-return', tool_name = 't', content = { a = 1 } }))
    local empty = load_block(request({ block_kind = 'tool-return', tool_name = 't', content = vim.NIL }))

    eq('call_00000000000000000000000000000001', structured.tool_call_id)
    eq({ a = 1 }, structured.content)
    eq(vim.NIL, empty.content)
    eq('success', structured.outcome)
    assert.is_nil(structured.content_file_digests)
    assert.is_nil(structured.retry)
  end)

  it('requires the tool name and content of a tool return, each reported at its own path', function()
    eq(
      { { 0, 'blocks', 0, 'tool_name' } },
      select(2, messages.load_json(request({ block_kind = 'tool-return', content = 'x' })))
    )
    eq(
      { { 0, 'blocks', 0, 'content' } },
      select(2, messages.load_json(request({ block_kind = 'tool-return', tool_name = 't' })))
    )
  end)

  it('checks the retry cause of a tool return against the tool causes', function()
    local block = { block_kind = 'tool-return', tool_name = 't', content = 'x', retry = { cause = 'no_output' } }

    eq({ { 0, 'blocks', 0, 'retry', 'cause' } }, select(2, messages.load_json(request(block))))
  end)

  it('requires retry feedback to carry a retry, whose cause is a feedback cause', function()
    local dumped =
      load_block(request({ block_kind = 'retry-feedback', content = 'again', retry = { cause = 'no_output' } }))

    eq({ cause = 'no_output' }, dumped.retry)
    assert.is_nil(messages.load_json(request({ block_kind = 'retry-feedback', content = 'again' })))
    assert.is_nil(
      messages.load_json(request({ block_kind = 'retry-feedback', content = 'x', retry = { cause = 'unknown_tool' } }))
    )
  end)

  it('accepts retry feedback content as a list of error details', function()
    local detail = { type = 'missing', loc = { 0, 'a' }, msg = 'm', input = vim.NIL }
    local dumped =
      load_block(request({ block_kind = 'retry-feedback', content = { detail }, retry = { cause = 'model_retry' } }))

    eq({ detail }, dumped.content)
  end)

  it('keeps text citations, rejecting a source without a kind and an empty citation', function()
    local source = { kind = 'web', url = 'u' }
    local ok =
      load_block(encode_response({ block_kind = 'text', content = 'a', citations = { { sources = { source } } } }))

    eq({ 'u', {} }, { ok.citations[1].sources[1].url, ok.citations[1].sources[1].excerpts })
    eq(
      { { 0, 'blocks', 0, 'citations', 0, 'sources', 0 } },
      select(
        2,
        messages.load_json(
          encode_response({ block_kind = 'text', content = 'a', citations = { { sources = { { url = 'u' } } } } })
        )
      )
    )
    assert.is_nil(
      messages.load_json(encode_response({ block_kind = 'text', content = 'a', citations = { { sources = {} } } }))
    )
  end)

  it('dumps thinking with its signature', function()
    eq('sig', load_block(encode_response({ block_kind = 'thinking', content = 't', signature = 'sig' })).signature)
  end)

  it('dumps a tool call with a generated id when none is given, and string or object args', function()
    local generated = load_block(encode_response({ block_kind = 'tool-call', tool_name = 't' }))
    local text_args = load_block(encode_response({ block_kind = 'tool-call', tool_name = 't', args = '{"a":1}' }))
    local object_args = load_block(encode_response({ block_kind = 'tool-call', tool_name = 't', args = { a = false } }))

    local stored = encode_response({ block_kind = 'tool-call', tool_name = 't', args = '{}' })
    local history = assert(messages.load_json(stored))
    eq('{}', history[1].blocks[1].raw_arguments)
    assert.is_nil(history[1].blocks[1].args)

    eq('call_00000000000000000000000000000001', generated.tool_call_id)
    eq({ '{"a":1}', { a = false } }, { text_args.args, object_args.args })
    assert.is_nil(generated.args)
  end)

  it('rejects tool call args that are neither text nor an object', function()
    local _, errors = messages.load_json(encode_response({ block_kind = 'tool-call', tool_name = 't', args = 3 }))

    eq({ { 0, 'blocks', 0, 'args' } }, errors)
  end)

  it('keeps false and null values nested in provider details', function()
    local dumped =
      load_block(encode_response({ block_kind = 'text', content = 'a', provider_details = { b = false, c = vim.NIL } }))

    eq({ b = false, c = vim.NIL }, dumped.provider_details)
  end)

  it('converts binary values nested in tool return content and keeps every other value as given', function()
    local binary = { kind = 'binary', data = 'aGk=', media_type = 'text/plain' }
    local dumped = load_block(encode_response({
      block_kind = 'native-tool-return',
      tool_name = 't',
      content = { list = { binary, { kind = 'document-url', url = 'u' } }, [''] = 1 },
    }))

    eq('c22b5f', dumped.content.list[1].identifier)
    eq({ kind = 'document-url', url = 'u' }, dumped.content.list[2])
  end)
end)

describe('agent.messages structured content:', function()
  local function load_content_item(content)
    return load_block(request({ block_kind = 'prompt', content = { content } })).content[1]
  end

  it('renders object content as compact json with the keys sorted at every depth', function()
    local text =
      '[{"kind":"request","blocks":[{"block_kind":"prompt","content":[{"kind":"structured-content","tag":"s","value":{"z":{"y":"<&>","x":[1,{"b":null,"a":false}]},"a":"é/"}}]}]}]'
    local item = messages.dump(assert(messages.load_json(text)))[1].blocks[1].content[1]

    eq('<s>{"a":"é/","z":{"x":[1,{"a":false,"b":null}],"y":"<&>"}}</s>', item.content)
  end)

  it('renders object content as xml over sorted keys, with item elements for keys that are not names', function()
    local item = load_content_item({
      kind = 'structured-content',
      format = 'xml',
      tag = 's',
      value = { ['b c'] = { y = 1, x = 2 }, a = { true, vim.NIL } },
    })

    eq(
      '<s>\n  <a>\n    <item>True</item>\n    <item>null</item>\n  </a>\n  <item key="b c">\n    <x>2</x>\n    <y>1</y>\n  </item>\n</s>',
      item.content
    )
  end)

  it('keeps given content and never dumps the format', function()
    local item = load_content_item({ kind = 'structured-content', format = 'xml', value = 1, content = 'kept' })

    eq('kept', item.content)
    assert.is_nil(item.format)
  end)
end)

describe('agent.messages capability data:', function()
  local function dump_capability(overrides)
    return load_block(request(build_capability(overrides)))
  end

  it('generates the record id from the injected counter and the timestamp from the injected clock', function()
    local block = dump_capability()

    eq({ 'rec_00000000000000000000000000000001', '2000-01-01T00:00:00Z' }, { block.record_id, block.timestamp })
  end)

  it('keeps an unknown kind payload in data and does not flatten extra keys', function()
    local block = dump_capability({ extra_one = 1, data = { deep = vim.NIL, z = 2 } })

    eq({ deep = vim.NIL, z = 2 }, block.data)
    assert.is_nil(block.extra_one)
  end)

  it('dumps data when it was given, empty or not, and leaves it out otherwise', function()
    eq(vim.empty_dict(), dump_capability({ data = vim.empty_dict() }).data)
    assert.is_nil(dump_capability().data)
  end)

  it('takes the attributes from data', function()
    local rendering = { voice = 'data', tag = 'thing', attributes = { 'name' } }

    eq('n', dump_capability({ rendering = rendering, data = { name = 'n' } }).data.name)
  end)

  it('accepts attribute names the payload does not carry, with or without a payload', function()
    local rendering = { voice = 'data', tag = 'thing', attributes = { 'name', 'other' } }

    assert.is_not_nil(messages.load_json(request(build_capability({ rendering = rendering, data = { name = 'n' } }))))
    assert.is_not_nil(messages.load_json(request(build_capability({ rendering = rendering }))))
    assert.is_not_nil(
      messages.load_json(request(build_capability({ rendering = rendering, data = { name = vim.NIL } })))
    )
    assert.is_nil(messages.load_json(request(build_capability({ rendering = rendering, data = { name = true } }))))
    assert.is_nil(messages.load_json(request(build_capability({ rendering = rendering, data = { name = 1.5 } }))))
  end)

  it('loads a block without a kind as an unknown kind named by the empty string', function()
    local block = build_capability()

    block.kind = nil
    eq('', load_block(request(block)).kind)
  end)

  it('accepts a tagged block with empty list content, with or without a payload', function()
    assert.is_not_nil(messages.load_json(request(build_capability({ content = {} }))))
    assert.is_not_nil(messages.load_json(request(build_capability({ content = {}, data = { k = 1 } }))))
  end)

  it('accepts a capability source whatever the block capability id is', function()
    local source = { source_kind = 'capability', capability_id = 'c', authority = 'user' }

    assert.is_not_nil(messages.load_json(request(build_capability({ source = source, capability_id = 'c' }))))
    assert.is_not_nil(messages.load_json(request(build_capability({ source = source }))))
    assert.is_not_nil(messages.load_json(request(build_capability({ source = source, capability_id = 'd' }))))
  end)
end)
