local env = require('agent.testing.env')
local messages = require('agent.messages')
local object = require('core.utils.object')

local eq = assert.are.same

local BASES = {
  request = {
    prompt = { content = 'a' },
    ['system-prompt'] = { content = 'a' },
    ['tool-return'] = { tool_name = 't', content = 'a' },
    ['retry-feedback'] = { content = 'a', retry = { cause = 'no_output' } },
    speech = { speaker = 'user' },
    ['tool-search-return'] = { content = { discovered_tools = {} } },
    ['capability-load-return'] = { content = vim.empty_dict() },
    capability = {
      source = { source_kind = 'user' },
      content = 'x',
      kind = 'my.thing',
      rendering = { voice = 'data', tag = 'thing' },
    },
    compaction = {},
    ['instruction-baseline'] = { instructions = {} },
    ['instruction-delta'] = { id = vim.NIL, content = vim.NIL },
    ['capability-load-delta'] = {},
    ['tool-availability-delta'] = {},
    ['model-settings-delta'] = { settings = vim.empty_dict() },
  },
  response = {
    text = { content = 'a' },
    thinking = { content = 'a' },
    ['tool-call'] = { tool_name = 't' },
    ['native-tool-call'] = { tool_name = 't' },
    ['tool-search-call'] = {},
    ['native-tool-return'] = { tool_name = 't', content = 'a' },
    ['native-tool-search-return'] = { content = { discovered_tools = {} } },
    ['native-tool-search-call'] = {},
    ['capability-load-call'] = { args = { id = 'c' } },
    speech = { speaker = 'assistant' },
    file = { content = { data = '', media_type = 'text/plain' } },
    compaction = {},
  },
}

local function decode(text)
  return vim.json.decode(text, { luanil = { object = false, array = false } })
end

local function load_messages(list)
  local history, errors = messages.load_json(vim.json.encode(list), env.freeze())

  if errors then
    table.sort(errors, function(a, b)
      return vim.json.encode(a) < vim.json.encode(b)
    end)

    return nil, errors
  end

  return decode(messages.dump_json(history))[1]
end

local function build_block(direction, kind, field, value)
  local block = object.deep_copy(BASES[direction][kind])
  block.block_kind = kind

  if field then block[field] = value end

  return block
end

local function collect_changes(before, after)
  local changes = {}

  for key, value in pairs(after) do
    if key ~= 'blocks' and not vim.deep_equal(before[key], value) then changes[key] = value end
  end

  for key in pairs(before) do
    if key ~= 'blocks' and after[key] == nil then changes[key] = vim.NIL end
  end

  return changes
end

local function check_block(direction, kind, example)
  local base = assert(load_messages({ { kind = direction, blocks = { build_block(direction, kind) } } }))
  local block = build_block(direction, kind, example[1], example[2])

  if example.missing then block[example.missing] = nil end

  local message, errors = load_messages({ { kind = direction, blocks = { block } } })

  if example.errors then return eq(example.errors, errors) end

  assert.is_nil(errors, vim.inspect(errors))
  eq(example.changes or { [example[1]] = example[2] }, collect_changes(base.blocks[1], message.blocks[1]))
  eq(example.message or {}, collect_changes(base, message))
end

local function check_envelope(direction, example)
  local base = assert(load_messages({ { kind = direction, blocks = {} } }))
  local message, errors = load_messages({ { kind = direction, blocks = {}, [example[1]] = example[2] } })

  if example.errors then return eq(example.errors, errors) end

  assert.is_nil(errors, vim.inspect(errors))
  eq(example.changes or { [example[1]] = example[2] }, collect_changes(base, message))
end

describe('agent.messages fields:', function()
  describe('request envelope', function()
    it('accepts and dumps these envelope values', function()
      for _, example in ipairs({
        { 'conversation_id', ' ' },
        { 'conversation_id', '' },
        { 'conversation_id', vim.NIL, changes = {} },
        { 'instructions', ' ' },
        { 'instructions', vim.NIL, changes = {} },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { [''] = 0 } },
        { 'metadata', vim.empty_dict() },
        { 'run_id', ' ' },
        { 'run_id', '' },
        { 'run_id', vim.NIL, changes = {} },
        { 'state', 'complete', changes = {} },
        { 'state', 'interrupted' },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'timestamp', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_envelope('request', example)
      end
    end)

    it('rejects these envelope values at their paths', function()
      for _, example in ipairs({
        { 'conversation_id', 0, errors = { { 0, 'conversation_id' } } },
        { 'conversation_id', {}, errors = { { 0, 'conversation_id' } } },
        { 'conversation_id', true, errors = { { 0, 'conversation_id' } } },
        { 'conversation_id', vim.empty_dict(), errors = { { 0, 'conversation_id' } } },
        { 'instructions', 1, errors = { { 0, 'instructions' } } },
        { 'instructions', {}, errors = { { 0, 'instructions' } } },
        { 'instructions', true, errors = { { 0, 'instructions' } } },
        { 'instructions', vim.empty_dict(), errors = { { 0, 'instructions' } } },
        { 'metadata', 'true', errors = { { 0, 'metadata' } } },
        { 'metadata', 123, errors = { { 0, 'metadata' } } },
        { 'metadata', {}, errors = { { 0, 'metadata' } } },
        { 'metadata', true, errors = { { 0, 'metadata' } } },
        { 'run_id', 0, errors = { { 0, 'run_id' } } },
        { 'run_id', {}, errors = { { 0, 'run_id' } } },
        { 'run_id', true, errors = { { 0, 'run_id' } } },
        { 'run_id', vim.empty_dict(), errors = { { 0, 'run_id' } } },
        { 'state', '1', errors = { { 0, 'state' } } },
        { 'state', 0, errors = { { 0, 'state' } } },
        { 'state', {}, errors = { { 0, 'state' } } },
        { 'state', vim.NIL, errors = { { 0, 'state' } } },
        { 'state', true, errors = { { 0, 'state' } } },
        { 'state', vim.empty_dict(), errors = { { 0, 'state' } } },
        { 'timestamp', '2026-12-06T10:00:00', errors = { { 0, 'timestamp' } } },
        { 'timestamp', 1, errors = { { 0, 'timestamp' } } },
        { 'timestamp', {}, errors = { { 0, 'timestamp' } } },
        { 'timestamp', true, errors = { { 0, 'timestamp' } } },
        { 'timestamp', vim.empty_dict(), errors = { { 0, 'timestamp' } } },
      }) do
        check_envelope('request', example)
      end
    end)
  end)

  describe('request capability', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'capability_id', ' ' },
        { 'capability_id', '' },
        { 'capability_id', vim.NIL, changes = {} },
        { 'content', ' ' },
        { 'content', '' },
        { 'content', {} },
        { 'content', { { kind = 'cache-point', ttl = '5m' } } },
        { 'content', { { kind = 'cache-point' } }, changes = { content = { { kind = 'cache-point', ttl = '5m' } } } },
        {
          'content',
          { format = 'xml', metadata = 2147483647, tag = 'tag_two', value = 7 },
          changes = {
            content = {
              content = '<tag_two>7</tag_two>',
              kind = 'structured-content',
              metadata = 2147483647,
              tag = 'tag_two',
              value = 7,
            },
          },
        },
        { 'data', { ['x y'] = { 2 } } },
        { 'data', vim.empty_dict() },
        { 'kind', ' ' },
        { 'kind', '' },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { nested = 1 } },
        { 'metadata', vim.empty_dict() },
        { 'record_id', ' ' },
        { 'record_id', '' },
        {
          'rendering',
          {
            attributes = {},
            tag = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
            voice = 'data',
          },
        },
        { 'rendering', { tag = 'a' }, changes = { rendering = { attributes = {}, tag = 'a', voice = 'data' } } },
        { 'scope', 'conversation', changes = {} },
        {
          'source',
          { harness = '', source_kind = 'imported', unexpected_field = 1 },
          changes = { source = { harness = '', source_kind = 'imported' } },
        },
        { 'source', { source_kind = 'operator' } },
        { 'source', { source_kind = 'user' }, changes = {} },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
      }) do
        check_block('request', 'capability', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'capability_id', 0, errors = { { 0, 'blocks', 0, 'capability_id' } } },
        { 'capability_id', true, errors = { { 0, 'blocks', 0, 'capability_id' } } },
        { 'content', 1, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'kind', 1, errors = { { 0, 'blocks', 0, 'kind' } } },
        { 'kind', vim.NIL, errors = { { 0, 'blocks', 0, 'kind' } } },
        { 'kind', true, errors = { { 0, 'blocks', 0, 'kind' } } },
        { 'record_id', vim.NIL, errors = { { 0, 'blocks', 0, 'record_id' } } },
        { 'record_id', true, errors = { { 0, 'blocks', 0, 'record_id' } } },
        { 'rendering', 'x', errors = { { 0, 'blocks', 0, 'rendering' } } },
        { 'rendering', 1, errors = { { 0, 'blocks', 0, 'rendering' } } },
        { 'rendering', vim.NIL, errors = { { 0, 'blocks', 0, 'rendering' } } },
        { 'rendering', { tag = '' }, errors = { {} } },
        { 'rendering', vim.empty_dict(), errors = { {} } },
        { 'scope', 'request', errors = { {} } },
        { 'source', 'x', errors = { { 0, 'blocks', 0, 'source' } } },
        { 'source', 1, errors = { { 0, 'blocks', 0, 'source' } } },
        { 'source', vim.NIL, errors = { { 0, 'blocks', 0, 'source' } } },
        { 'source', { author = vim.NIL, source_kind = 'model' }, errors = { { 0, 'blocks', 0, 'source', 'author' } } },
        {
          'source',
          { authority = '1', path = 'hello world', source_kind = 'workspace' },
          errors = { { 0, 'blocks', 0, 'source', 'authority' } },
        },
        {
          'source',
          { authority = 'user', path = 0, source_kind = 'workspace' },
          errors = { { 0, 'blocks', 0, 'source', 'path' } },
        },
        {
          'source',
          { harness = vim.empty_dict(), source_kind = 'imported' },
          errors = { { 0, 'blocks', 0, 'source', 'harness' } },
        },
        {
          'source',
          { source_kind = 'tool-result', tool_name = 1 },
          errors = { { 0, 'blocks', 0, 'source', 'tool_name' } },
        },
        { 'source', { source_kind = 'x' }, errors = { { 0, 'blocks', 0, 'source' } } },
        { 'timestamp', '1700000000', errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.NIL, errors = { { 0, 'blocks', 0, 'timestamp' } } },
      }) do
        check_block('request', 'capability', example)
      end
    end)

    it('handles each required field being absent', function()
      for _, example in ipairs({
        { missing = 'kind', changes = { kind = '' } },
        { missing = 'rendering', errors = { {} } },
      }) do
        check_block('request', 'capability', example)
      end
    end)
  end)

  describe('request capability-load-delta', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'loaded', { '', '\0\31' } },
        { 'loaded', {}, changes = {} },
        { 'tool_call_id', '0' },
        { 'tool_call_id', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'capability-load-delta', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'loaded', 'x', errors = { { 0, 'blocks', 0, 'loaded' } } },
        { 'loaded', 1, errors = { { 0, 'blocks', 0, 'loaded' } } },
        { 'loaded', vim.NIL, errors = { { 0, 'blocks', 0, 'loaded' } } },
        { 'loaded', true, errors = { { 0, 'blocks', 0, 'loaded' } } },
        { 'loaded', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'loaded' } } },
        { 'tool_call_id', 0, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', {}, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', true, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
      }) do
        check_block('request', 'capability-load-delta', example)
      end
    end)
  end)

  describe('request capability-load-return', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', { message = 'tab\there' } },
        { 'content', vim.empty_dict(), changes = {} },
        { 'metadata', 9007199254740992 },
        { 'metadata', { vim.NIL, ' ' } },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { b = vim.NIL, kind = 'no-such-kind' } },
        { 'metadata', vim.empty_dict() },
        { 'outcome', 'success', changes = {} },
        { 'retry', vim.NIL, changes = {} },
        { 'retry', { attempt = 1, cause = 'unavailable_tool' } },
        {
          'retry',
          { cause = 'unknown_tool', max_retries = vim.NIL },
          changes = { retry = { cause = 'unknown_tool' } },
        },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T23:30:00-08:00', changes = { timestamp = '2026-12-07T07:30:00Z' } },
        { 'tool_call_id', ' ' },
        { 'tool_call_id', '' },
        { 'tool_kind', 'capability-load' },
        { 'tool_name', 'load_capability', changes = {} },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
      }) do
        check_block('request', 'capability-load-return', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'retry', {}, errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'retry', true, errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'timestamp', 'not a date', errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.NIL, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'tool_call_id', true, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'ui_visibility', '1', errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', {}, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('request', 'capability-load-return', example)
      end
    end)
  end)

  describe('request compaction', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', ' ' },
        { 'content', vim.NIL, changes = {} },
        { 'id', vim.NIL, changes = {} },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { type = 1 } },
        { 'metadata', vim.empty_dict() },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_name', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'compaction', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'content', 1, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', {}, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'content' } } },
        { 'id', '', errors = { { 0 } } },
        { 'id', '\n', errors = { { 0 } } },
        { 'id', 0, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'id' } } },
        { 'metadata', 'true', errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'metadata', 1, errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'metadata', true, errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'provider_details', 'x', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', 1, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', { ['x y'] = vim.NIL }, errors = { { 0 } } },
        { 'provider_details', vim.empty_dict(), errors = { { 0 } } },
        { 'provider_name', ' ', errors = { { 0 } } },
        { 'provider_name', '', errors = { { 0 } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
      }) do
        check_block('request', 'compaction', example)
      end
    end)
  end)

  describe('request instruction-baseline', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'instructions', {}, changes = {} },
        {
          'instructions',
          { { block_kind = 'instruction', content = 'null' } },
          changes = {
            instructions = { { block_kind = 'instruction', content = 'null', dynamic = false, on_change = 'rewrite' } },
          },
        },
        { 'instructions', { { block_kind = 'instruction-digest', content_hash = 'ünïcødé', dynamic = true } } },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'instruction-baseline', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'instructions', 'x', errors = { { 0, 'blocks', 0, 'instructions' } } },
        { 'instructions', 123, errors = { { 0, 'blocks', 0, 'instructions' } } },
        {
          'instructions',
          { { block_kind = '1', content = '{"a": 1}', id = vim.NIL, name = '' } },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'block_kind' } },
        },
        {
          'instructions',
          { { block_kind = '1', content_hash = ' ' } },
          errors = {
            { 0, 'blocks', 0, 'instructions', 0, 'block_kind' },
            { 0, 'blocks', 0, 'instructions', 0, 'content' },
          },
        },
        {
          'instructions',
          { { block_kind = 'instruction', content = ' ', dynamic = {} } },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'dynamic' } },
        },
        {
          'instructions',
          {
            {
              block_kind = 'instruction',
              content = ' ',
              dynamic = true,
              id = {
                name = ' ',
                source = {
                  id = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                  kind = 'toolset',
                },
              },
              on_change = 'rewrite',
            },
            { block_kind = 'instruction', content = {}, dynamic = true, id = vim.NIL },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 1, 'content' } },
        },
        {
          'instructions',
          {
            { block_kind = 'instruction', content = ' ', dynamic = true, name = '\n', on_change = 'rewrite' },
            {
              block_kind = 'instruction-digest',
              content_hash = vim.empty_dict(),
              dynamic = true,
              id = { source = { id = 'null', kind = 'toolset' } },
            },
            { block_kind = 'instruction-digest', content_hash = 'tab\there', dynamic = true },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 1, 'content_hash' } },
        },
        {
          'instructions',
          { { block_kind = 'instruction', content = '', name = 1 } },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'name' } },
        },
        {
          'instructions',
          {
            {
              block_kind = 'instruction',
              content = 'ünïcødé',
              dynamic = false,
              id = vim.NIL,
              on_change = 'append',
            },
            { block_kind = 'instruction', content = '\0\31', id = 0, name = vim.NIL },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 1, 'id' } },
        },
        {
          'instructions',
          { { block_kind = 'instruction', content = '日本語', id = vim.NIL, name = vim.NIL, on_change = vim.NIL } },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'on_change' } },
        },
        {
          'instructions',
          {
            { block_kind = 'instruction', content = 'a', dynamic = true, on_change = 'rewrite' },
            { block_kind = 'instruction', content = 'quote"back\\slash', dynamic = false, on_change = true },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 1, 'on_change' } },
        },
        {
          'instructions',
          {
            {
              block_kind = 'instruction',
              content = 'hello world',
              dynamic = false,
              name = 'hello world',
              on_change = 'append',
            },
            { block_kind = 'instruction-digest', content_hash = '', dynamic = {} },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 1, 'dynamic' } },
        },
        {
          'instructions',
          {
            { block_kind = 'instruction', content = 'hello world' },
            { block_kind = 'instruction-digest', content_hash = 'quote"back\\slash', dynamic = true },
            { block_kind = 'instruction', content = '\0\31', dynamic = false, name = {} },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 2, 'name' } },
        },
        {
          'instructions',
          {
            { block_kind = 'instruction', content = 'null' },
            {
              block_kind = 'instruction',
              content = '',
              dynamic = false,
              id = vim.NIL,
              name = 'a',
              on_change = 'rewrite',
            },
            { block_kind = 'instruction-digest', content_hash = ' ', dynamic = 1, id = vim.NIL },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 2, 'dynamic' } },
        },
        {
          'instructions',
          {
            {
              block_kind = 'instruction',
              content = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              dynamic = false,
              id = { source = 0 },
            },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'id', 'source' } },
        },
        {
          'instructions',
          { { block_kind = 'instruction', content = true, dynamic = true } },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'content' } },
        },
        {
          'instructions',
          { { block_kind = 'instruction-digest', content_hash = '', id = 123 } },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'id' } },
        },
        {
          'instructions',
          {
            { block_kind = 'instruction-digest', content_hash = '\0\31' },
            { block_kind = 'x', content = '\n', name = vim.NIL },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 1, 'block_kind' } },
        },
        {
          'instructions',
          {
            { block_kind = 'instruction-digest', content_hash = 'null', dynamic = false },
            { block_kind = 'instruction', content = 'quote"back\\slash', on_change = 'rewrite' },
            { block_kind = 'no-such-part_kind', content_hash = '' },
          },
          errors = {
            { 0, 'blocks', 0, 'instructions', 2, 'block_kind' },
            { 0, 'blocks', 0, 'instructions', 2, 'content' },
          },
        },
        {
          'instructions',
          {
            {
              block_kind = 'instruction-digest',
              content_hash = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              dynamic = false,
            },
            { block_kind = 'instruction', content = 'null', dynamic = false, id = vim.NIL, on_change = 'append' },
            { block_kind = 'x', content = '日本語', name = 'tab\there' },
          },
          errors = { { 0, 'blocks', 0, 'instructions', 2, 'block_kind' } },
        },
        {
          'instructions',
          { { block_kind = 'instruction-digest', content_hash = vim.NIL } },
          errors = { { 0, 'blocks', 0, 'instructions', 0, 'content_hash' } },
        },
        { 'instructions', vim.NIL, errors = { { 0, 'blocks', 0, 'instructions' } } },
        { 'instructions', true, errors = { { 0, 'blocks', 0, 'instructions' } } },
        { 'instructions', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'instructions' } } },
      }) do
        check_block('request', 'instruction-baseline', example)
      end
    end)
  end)

  describe('request instruction-delta', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'authority', 'none' },
        { 'authority', 'operator', changes = {} },
        { 'base_hash', ' ' },
        { 'base_hash', vim.NIL, changes = {} },
        { 'content', ' ' },
        { 'content', '' },
        { 'content', vim.NIL, changes = {} },
        { 'id', 'true', changes = {} },
        { 'id', vim.NIL, changes = {} },
        { 'id', { source = { id = '', kind = 'toolset' } }, changes = { id = 'toolset:' } },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'instruction-delta', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'authority', '1', errors = { { 0, 'blocks', 0, 'authority' } } },
        { 'authority', 1, errors = { { 0, 'blocks', 0, 'authority' } } },
        { 'authority', {}, errors = { { 0, 'blocks', 0, 'authority' } } },
        { 'authority', vim.NIL, errors = { { 0, 'blocks', 0, 'authority' } } },
        { 'authority', true, errors = { { 0, 'blocks', 0, 'authority' } } },
        { 'authority', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'authority' } } },
        { 'base_hash', 123, errors = { { 0, 'blocks', 0, 'base_hash' } } },
        { 'base_hash', {}, errors = { { 0, 'blocks', 0, 'base_hash' } } },
        { 'base_hash', true, errors = { { 0, 'blocks', 0, 'base_hash' } } },
        { 'base_hash', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'base_hash' } } },
        { 'content', 0, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', {}, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'content' } } },
        { 'id', 1, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', { source = { kind = vim.NIL } }, errors = { { 0, 'blocks', 0, 'id', 'source', 'kind' } } },
      }) do
        check_block('request', 'instruction-delta', example)
      end
    end)
  end)

  describe('request model-settings-delta', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'settings', { thinking = 'low' } },
        { 'settings', { thinking = vim.NIL }, changes = {} },
        { 'settings', vim.empty_dict(), changes = {} },
        { 'top_level', false, changes = {} },
        { 'top_level', true },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'model-settings-delta', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'settings', 'x', errors = { { 0, 'blocks', 0, 'settings' } } },
        { 'settings', 1, errors = { { 0, 'blocks', 0, 'settings' } } },
        { 'settings', {}, errors = { { 0, 'blocks', 0, 'settings' } } },
        { 'settings', vim.NIL, errors = { { 0, 'blocks', 0, 'settings' } } },
        { 'settings', true, errors = { { 0, 'blocks', 0, 'settings' } } },
        { 'top_level', 'x', errors = { { 0, 'blocks', 0, 'top_level' } } },
        { 'top_level', 1, errors = { { 0, 'blocks', 0, 'top_level' } } },
        { 'top_level', {}, errors = { { 0, 'blocks', 0, 'top_level' } } },
        { 'top_level', vim.NIL, errors = { { 0, 'blocks', 0, 'top_level' } } },
        { 'top_level', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'top_level' } } },
      }) do
        check_block('request', 'model-settings-delta', example)
      end
    end)
  end)

  describe('request prompt', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', '{"a": 1}' },
        { 'content', {} },
        { 'content', { { content = '🙂', kind = 'text-content', metadata = false } } },
        { 'content', { { kind = 'cache-point' } }, changes = { content = { { kind = 'cache-point', ttl = '5m' } } } },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'prompt', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'content', 0, errors = { { 0, 'blocks', 0, 'content' } } },
        {
          'content',
          { '🙂', { file_id = ' ', kind = 'uploaded-file', provider_name = {} } },
          errors = { { 0, 'blocks', 0, 'content', 1, 'provider_name' } },
        },
        {
          'content',
          {
            { content = '0', kind = 'text-content' },
            {
              force_download = true,
              identifier = ' ',
              kind = 'document-url',
              media_type = '{"a": 1}',
              url = '{"a": 1}',
              vendor_metadata = 'true',
            },
          },
          errors = { { 0, 'blocks', 0, 'content', 1, 'vendor_metadata' } },
        },
        {
          'content',
          {
            {
              content = '\0\31',
              description = 'quote"back\\slash',
              format = 'xml',
              kind = 'structured-content',
              metadata = '0',
              tag = vim.NIL,
              value = vim.NIL,
            },
            { content = true, kind = 'text-content' },
          },
          errors = { { 0, 'blocks', 0, 'content', 1, 'content' } },
        },
        {
          'content',
          {
            { content = '\0\31', kind = 'text-content' },
            {
              force_download = false,
              identifier = 'tab\there',
              kind = 'audio-url',
              url = vim.NIL,
              vendor_metadata = vim.NIL,
            },
            { identifier = vim.NIL, kind = 'video-url', media_type = 'tab\there', url = 'ünïcødé' },
          },
          errors = { { 0, 'blocks', 0, 'content', 1, 'url' } },
        },
        {
          'content',
          {
            { content = '\0\31', kind = 'text-content' },
            { force_download = false, identifier = 1, kind = 'audio-url', url = '🙂', vendor_metadata = vim.NIL },
            { identifier = vim.NIL, kind = 'video-url', media_type = 'tab\there', url = 'ünïcødé' },
          },
          errors = { { 0, 'blocks', 0, 'content', 1, 'identifier' } },
        },
        {
          'content',
          {
            { content = 'hello world', kind = 'text-content' },
            {
              description = 0,
              format = 'xml',
              kind = 'structured-content',
              metadata = true,
              tag = 'tag_two',
              value = vim.empty_dict(),
            },
          },
          errors = { { 0, 'blocks', 0, 'content', 1, 'description' } },
        },
        {
          'content',
          {
            {
              content = 'quote"back\\slash',
              description = vim.empty_dict(),
              format = vim.NIL,
              kind = 'structured-content',
              tag = 'tag_two',
              value = 7,
            },
            '{"a": 1}',
          },
          errors = { { 0, 'blocks', 0, 'content', 0, 'description' } },
        },
        {
          'content',
          { { content = {}, kind = 'text-content' } },
          errors = { { 0, 'blocks', 0, 'content', 0, 'content' } },
        },
        {
          'content',
          {
            { data = 'AAECAwQFBgcICQoLDA0ODw==', kind = 'binary', media_type = '\n', vendor_metadata = vim.NIL },
            { data = 'AAECAwQFBgcICQoLDA0ODw==', kind = 'binary', media_type = 'audio/mpeg' },
            { kind = 'cache-point', ttl = vim.empty_dict() },
          },
          errors = { { 0, 'blocks', 0, 'content', 2, 'ttl' } },
        },
        {
          'content',
          {
            { file_id = '', identifier = vim.NIL, kind = 'uploaded-file', provider_name = 'google-vertex' },
            {
              force_download = 1,
              identifier = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              kind = 'document-url',
              url = ' ',
            },
          },
          errors = { { 0, 'blocks', 0, 'content', 1, 'force_download' } },
        },
        {
          'content',
          { { file_id = 'null', kind = 'uploaded-file', media_type = vim.empty_dict(), provider_name = 'google' } },
          errors = { { 0, 'blocks', 0, 'content', 0, 'media_type' } },
        },
        {
          'content',
          {
            {
              file_id = 1,
              identifier = '',
              kind = 'uploaded-file',
              provider_name = 'google-gla',
              vendor_metadata = vim.NIL,
            },
            { force_download = true, kind = 'video-url', media_type = vim.NIL, url = 'quote"back\\slash' },
            {
              content = '日本語',
              kind = 'text-content',
              metadata = {
                'tab\there',
                '{"a": 1}',
                'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
            },
          },
          errors = { { 0, 'blocks', 0, 'content', 0, 'file_id' } },
        },
        {
          'content',
          {
            { force_download = false, kind = 'image-url', url = 'quote"back\\slash', vendor_metadata = vim.NIL },
            'null',
            { identifier = true, kind = 'image-url', url = 'a', vendor_metadata = vim.NIL },
          },
          errors = { { 0, 'blocks', 0, 'content', 2, 'identifier' } },
        },
        {
          'content',
          { { format = {}, kind = 'structured-content', metadata = 'tab\there', tag = 'tag_two', value = 7 } },
          errors = { { 0, 'blocks', 0, 'content', 0, 'format' } },
        },
        {
          'content',
          {
            { format = vim.NIL, kind = 'structured-content', tag = 'ui_state', value = vim.NIL },
            '0',
            {
              file_id = 'a',
              identifier = vim.NIL,
              kind = 'true',
              provider_name = 'google-vertex',
              vendor_metadata = vim.NIL,
            },
          },
          errors = { { 0, 'blocks', 0, 'content', 2 } },
        },
        {
          'content',
          {
            { identifier = ' ', kind = 'image-url', media_type = vim.NIL, url = 'hello world', vendor_metadata = 'x' },
          },
          errors = { { 0, 'blocks', 0, 'content', 0, 'vendor_metadata' } },
        },
        {
          'content',
          {
            { identifier = vim.NIL, kind = 'document-url', media_type = vim.NIL, url = ' ' },
            { content = '0', kind = 'text-content' },
            {
              content = vim.NIL,
              description = vim.NIL,
              format = vim.NIL,
              kind = 'structured-content',
              tag = vim.NIL,
              value = 'text',
            },
          },
          errors = { { 0, 'blocks', 0, 'content', 2, 'content' } },
        },
        { 'content', { { kind = 'cache-point', ttl = true } }, errors = { { 0, 'blocks', 0, 'content', 0, 'ttl' } } },
        {
          'content',
          {
            { kind = 'cache-point' },
            { format = vim.NIL, kind = 'structured-content', tag = 1, value = { 1, { a = 0.5, k = 'v' } } },
          },
          errors = { { 0, 'blocks', 0, 'content', 1, 'tag' } },
        },
        {
          'content',
          { { kind = 'cache-point' }, { kind = 'true', ttl = '1h' } },
          errors = { { 0, 'blocks', 0, 'content', 1 } },
        },
        {
          'content',
          {
            { kind = 'video-url', media_type = vim.NIL, url = 'hello world', vendor_metadata = vim.NIL },
            '0',
            { kind = 'video-url', media_type = vim.NIL, url = vim.NIL, vendor_metadata = vim.NIL },
          },
          errors = { { 0, 'blocks', 0, 'content', 2, 'url' } },
        },
        { 'content', { { kind = 'x', ttl = '5m' } }, errors = { { 0, 'blocks', 0, 'content', 0 } } },
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'content' } } },
        { 'timestamp', '2026-12-06', errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', 1, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', {}, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.NIL, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', true, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'timestamp' } } },
      }) do
        check_block('request', 'prompt', example)
      end
    end)
  end)

  describe('request retry-feedback', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', ' ' },
        { 'content', 'a', changes = {} },
        { 'content', {} },
        { 'content', { { ctx = vim.empty_dict(), input = 2, loc = {}, msg = 'hello world', type = 'hello world' } } },
        { 'retry', { cause = 'model_retry', max_retries = vim.NIL }, changes = { retry = { cause = 'model_retry' } } },
        { 'retry', { cause = 'model_retry' } },
        { 'retry', { cause = 'no_output', max_retries = vim.NIL }, changes = {} },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'retry-feedback', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'content', 0, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'content' } } },
        { 'retry', 'x', errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'retry', 1, errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'retry', {}, errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'retry', vim.NIL, errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'retry', true, errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'timestamp', 1, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', {}, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.NIL, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', true, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'timestamp' } } },
      }) do
        check_block('request', 'retry-feedback', example)
      end
    end)
  end)

  describe('request speech', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'audio', vim.NIL, changes = {} },
        { 'audio', { data = '+/++', identifier = '\n', kind = 'binary', media_type = 'image/webp' } },
        {
          'audio',
          { data = 'YQ==', kind = 'binary', media_type = 'audio/ogg' },
          changes = { audio = { data = 'YQ==', identifier = '86f7e4', kind = 'binary', media_type = 'audio/ogg' } },
        },
        { 'id', ' ' },
        { 'id', '' },
        { 'id', vim.NIL, changes = {} },
        { 'interrupted_at_ms', 0 },
        { 'interrupted_at_ms', 9007199254740992 },
        { 'interrupted_at_ms', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { b = vim.NIL } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'speaker', 'user', changes = {} },
        { 'timestamps', {} },
        {
          'timestamps',
          {
            {
              duration_ms = 255,
              granularity = 'word',
              start_ms = -2147483648,
              text = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
            },
          },
        },
        {
          'timestamps',
          { { duration_ms = 255, start_ms = 9007199254740992, text = '0' } },
          changes = {
            timestamps = { { duration_ms = 255, granularity = 'word', start_ms = 9007199254740992, text = '0' } },
          },
        },
        { 'timestamps', vim.NIL, changes = {} },
        { 'transcript', ' ' },
        { 'transcript', '' },
        { 'transcript', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'speech', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'audio', 'x', errors = { { 0, 'blocks', 0, 'audio' } } },
        { 'audio', 0, errors = { { 0, 'blocks', 0, 'audio' } } },
        { 'audio', {}, errors = { { 0, 'blocks', 0, 'audio' } } },
        { 'audio', true, errors = { { 0, 'blocks', 0, 'audio' } } },
        {
          'audio',
          { data = '', identifier = 0, kind = 'binary', media_type = 'image/png', vendor_metadata = vim.NIL },
          errors = { { 0, 'blocks', 0, 'audio', 'identifier' } },
        },
        {
          'audio',
          { data = '-_--', kind = 'x', media_type = 'image/png' },
          errors = { { 0, 'blocks', 0, 'audio', 'kind' } },
        },
        {
          'audio',
          {
            data = 'AAECAwQFBgcICQoLDA0ODw==',
            kind = 'binary',
            media_type = {},
            vendor_metadata = { type = { kind = '\n', ['x y'] = 'quote"back\\slash' } },
          },
          errors = { { 0, 'blocks', 0, 'audio', 'media_type' } },
        },
        {
          'audio',
          { data = vim.NIL, kind = 'binary', media_type = 'audio/mpeg' },
          errors = { { 0, 'blocks', 0, 'audio', 'data' } },
        },
        { 'id', 0, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'id' } } },
        { 'interrupted_at_ms', '1', errors = { { 0, 'blocks', 0, 'interrupted_at_ms' } } },
        { 'interrupted_at_ms', {}, errors = { { 0, 'blocks', 0, 'interrupted_at_ms' } } },
        { 'interrupted_at_ms', true, errors = { { 0, 'blocks', 0, 'interrupted_at_ms' } } },
        { 'interrupted_at_ms', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'interrupted_at_ms' } } },
        { 'provider_details', 1, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 123, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'speaker', 'assistant', errors = { { 0 } } },
        { 'speaker', 0, errors = { { 0, 'blocks', 0, 'speaker' } } },
        { 'speaker', {}, errors = { { 0, 'blocks', 0, 'speaker' } } },
        { 'speaker', vim.NIL, errors = { { 0, 'blocks', 0, 'speaker' } } },
        { 'speaker', true, errors = { { 0, 'blocks', 0, 'speaker' } } },
        { 'speaker', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'speaker' } } },
        { 'timestamps', '1', errors = { { 0, 'blocks', 0, 'timestamps' } } },
        { 'timestamps', 1, errors = { { 0, 'blocks', 0, 'timestamps' } } },
        { 'timestamps', true, errors = { { 0, 'blocks', 0, 'timestamps' } } },
        { 'timestamps', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'timestamps' } } },
        { 'transcript', 0, errors = { { 0, 'blocks', 0, 'transcript' } } },
        { 'transcript', {}, errors = { { 0, 'blocks', 0, 'transcript' } } },
        { 'transcript', true, errors = { { 0, 'blocks', 0, 'transcript' } } },
        { 'transcript', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'transcript' } } },
      }) do
        check_block('request', 'speech', example)
      end
    end)
  end)

  describe('request system-prompt', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', ' ' },
        { 'content', '' },
        { 'content', 'a', changes = {} },
        { 'context_id', ' ' },
        { 'context_id', vim.NIL, changes = {} },
        { 'dynamic_ref', ' ' },
        { 'dynamic_ref', '' },
        { 'dynamic_ref', vim.NIL, changes = {} },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { type = 2 } },
        { 'metadata', vim.empty_dict() },
        { 'scope', 'conversation', changes = {} },
        { 'scope', 'request' },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'system-prompt', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'content', 1, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', {}, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'content' } } },
        { 'context_id', 123, errors = { { 0, 'blocks', 0, 'context_id' } } },
        { 'context_id', {}, errors = { { 0, 'blocks', 0, 'context_id' } } },
        { 'context_id', true, errors = { { 0, 'blocks', 0, 'context_id' } } },
        { 'context_id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'context_id' } } },
        { 'dynamic_ref', 1, errors = { { 0, 'blocks', 0, 'dynamic_ref' } } },
        { 'dynamic_ref', {}, errors = { { 0, 'blocks', 0, 'dynamic_ref' } } },
        { 'dynamic_ref', true, errors = { { 0, 'blocks', 0, 'dynamic_ref' } } },
        { 'dynamic_ref', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'dynamic_ref' } } },
        { 'metadata', 'x', errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'metadata', 0, errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'metadata', {}, errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'metadata', true, errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'scope', 123, errors = { { 0, 'blocks', 0, 'scope' } } },
        { 'scope', {}, errors = { { 0, 'blocks', 0, 'scope' } } },
        { 'scope', vim.NIL, errors = { { 0, 'blocks', 0, 'scope' } } },
        { 'scope', true, errors = { { 0, 'blocks', 0, 'scope' } } },
        { 'scope', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'scope' } } },
        { 'timestamp', '2026-12-06', errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', 123, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', {}, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.NIL, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', true, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'timestamp' } } },
      }) do
        check_block('request', 'system-prompt', example)
      end
    end)
  end)

  describe('request tool-availability-delta', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'tool_call_id', 'a' },
        { 'tool_call_id', vim.NIL, changes = {} },
        { 'tools_added', { 'a' } },
        { 'tools_added', {}, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'tool-availability-delta', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'tool_call_id', 1, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', {}, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', true, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tools_added', 'x', errors = { { 0, 'blocks', 0, 'tools_added' } } },
        { 'tools_added', 123, errors = { { 0, 'blocks', 0, 'tools_added' } } },
        { 'tools_added', vim.NIL, errors = { { 0, 'blocks', 0, 'tools_added' } } },
        { 'tools_added', true, errors = { { 0, 'blocks', 0, 'tools_added' } } },
        { 'tools_added', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tools_added' } } },
      }) do
        check_block('request', 'tool-availability-delta', example)
      end
    end)
  end)

  describe('request tool-return', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', ' ' },
        { 'content', -2147483648 },
        { 'content', { 0 } },
        {
          'content',
          { {}, { data = '+/++', kind = 'binary', media_type = vim.empty_dict() } },
          changes = { content = { {}, { data = '+/++', kind = 'binary', media_type = {} } } },
        },
        { 'content', {} },
        { 'content', vim.NIL },
        { 'content', true },
        { 'content', { [''] = '' } },
        { 'content', { a = vim.empty_dict(), value = 'null' }, changes = { content = { a = {}, value = 'null' } } },
        { 'content', vim.empty_dict(), changes = { content = {} } },
        { 'metadata', '' },
        { 'metadata', '0' },
        { 'metadata', 0 },
        { 'metadata', { 0 } },
        { 'metadata', {} },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', true },
        { 'metadata', { value = vim.NIL } },
        { 'metadata', vim.empty_dict() },
        { 'outcome', 'denied' },
        { 'outcome', 'success', changes = {} },
        { 'retry', vim.NIL, changes = {} },
        { 'retry', { attempt = vim.NIL, cause = 'model_retry' }, changes = { retry = { cause = 'model_retry' } } },
        { 'retry', { cause = 'model_retry' } },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'tool_call_id', ' ' },
        { 'tool_call_id', '' },
        { 'tool_kind', ' ' },
        { 'tool_kind', '' },
        { 'tool_kind', vim.NIL, changes = {} },
        { 'tool_name', ' ' },
        { 'tool_name', '' },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('request', 'tool-return', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'outcome', 1, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', {}, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', vim.NIL, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', true, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'retry', 0, errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'timestamp', '1700000000', errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', 123, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', {}, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', true, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'tool_call_id', 1, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', {}, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_kind', 1, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', {}, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', true, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_name', 1, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', {}, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', true, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', 123, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', true, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('request', 'tool-return', example)
      end
    end)
  end)

  describe('request tool-search-return', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', { discovered_tools = {} }, changes = {} },
        { 'content', { discovered_tools = { { name = '0' } } } },
        { 'metadata', '{"a": 1}' },
        { 'metadata', 1 },
        { 'metadata', { vim.NIL, { kind = 'hello world', type = { false, { { 9007199254740992 } }, 7 } }, true } },
        { 'metadata', true },
        { 'metadata', { kind = '1', type = ' ' } },
        { 'outcome', 'success', changes = {} },
        { 'retry', vim.NIL, changes = {} },
        {
          'retry',
          { attempt = vim.NIL, cause = 'unavailable_tool' },
          changes = { retry = { cause = 'unavailable_tool' } },
        },
        { 'retry', { cause = 'unavailable_tool' } },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'timestamp', '2026-12-06T10:00:00Z' },
        { 'tool_call_id', ' ' },
        { 'tool_kind', 'tool-search' },
        { 'tool_name', 'search_tools', changes = {} },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
      }) do
        check_block('request', 'tool-search-return', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'retry', 'x', errors = { { 0, 'blocks', 0, 'retry' } } },
        { 'timestamp', '2026-12-06T10:00:00', errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'tool_name', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', 'true', errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('request', 'tool-search-return', example)
      end
    end)
  end)

  describe('response envelope', function()
    it('accepts and dumps these envelope values', function()
      for _, example in ipairs({
        { 'canonical_system', ' ' },
        { 'canonical_system', '' },
        { 'canonical_system', vim.NIL, changes = {} },
        { 'conversation_id', ' ' },
        { 'conversation_id', '' },
        { 'conversation_id', vim.NIL, changes = {} },
        { 'duration', 'P1D' },
        { 'duration', vim.NIL, changes = {} },
        { 'failed_attempts', {} },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1.5S',
              model_name = '\n',
              outcome = 'error',
              retry_after = vim.NIL,
              timestamp = '2026-12-06T10:00:00.5+00:00',
            },
          },
          changes = {
            failed_attempts = {
              {
                duration = 'PT1.5S',
                kind = 'fallback',
                model_name = '\n',
                outcome = 'error',
                timestamp = '2026-12-06T10:00:00.500000Z',
              },
            },
          },
        },
        { 'failed_attempts', vim.NIL, changes = {} },
        { 'finish_reason', 'stop' },
        { 'finish_reason', vim.NIL, changes = {} },
        { 'history_digest', ' ' },
        { 'history_digest', '' },
        { 'history_digest', vim.NIL, changes = {} },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { a = {} } },
        { 'metadata', vim.empty_dict() },
        { 'model_id', ' ' },
        { 'model_id', '' },
        { 'model_id', vim.NIL, changes = {} },
        { 'model_name', ' ' },
        { 'model_name', '' },
        { 'model_name', vim.NIL, changes = {} },
        { 'pricing_provider', ' ' },
        { 'pricing_provider', '' },
        { 'pricing_provider', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { b = 2 } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'provider_response_id', '' },
        { 'provider_response_id', '0' },
        { 'provider_response_id', vim.NIL, changes = {} },
        { 'provider_url', ' ' },
        { 'provider_url', '' },
        { 'provider_url', vim.NIL, changes = {} },
        { 'request_timestamp', '1970-01-01T00:00:00Z' },
        { 'request_timestamp', '2026-12-06T10:00:00+05:30', changes = { request_timestamp = '2026-12-06T04:30:00Z' } },
        { 'request_timestamp', vim.NIL, changes = {} },
        { 'run_id', ' ' },
        { 'run_id', '' },
        { 'run_id', vim.NIL, changes = {} },
        { 'state', 'complete', changes = {} },
        { 'state', 'suspended' },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        {
          'usage',
          { audio_seconds = 0, output_audio_tokens = 9007199254740992 },
          changes = {
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 9007199254740992,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
        { 'workspace_ref', vim.NIL, changes = {} },
        { 'workspace_ref', { id = '', provider = 'a' } },
      }) do
        check_envelope('response', example)
      end
    end)

    it('rejects these envelope values at their paths', function()
      for _, example in ipairs({
        { 'canonical_system', 1, errors = { { 0, 'canonical_system' } } },
        { 'canonical_system', {}, errors = { { 0, 'canonical_system' } } },
        { 'canonical_system', true, errors = { { 0, 'canonical_system' } } },
        { 'canonical_system', vim.empty_dict(), errors = { { 0, 'canonical_system' } } },
        { 'conversation_id', 1, errors = { { 0, 'conversation_id' } } },
        { 'conversation_id', true, errors = { { 0, 'conversation_id' } } },
        { 'conversation_id', vim.empty_dict(), errors = { { 0, 'conversation_id' } } },
        { 'duration', '00:00:01', errors = { { 0, 'duration' } } },
        { 'duration', 0, errors = { { 0, 'duration' } } },
        { 'duration', {}, errors = { { 0, 'duration' } } },
        { 'duration', true, errors = { { 0, 'duration' } } },
        { 'duration', vim.empty_dict(), errors = { { 0, 'duration' } } },
        { 'failed_attempts', '1', errors = { { 0, 'failed_attempts' } } },
        { 'failed_attempts', 1, errors = { { 0, 'failed_attempts' } } },
        {
          'failed_attempts',
          { { duration = '-PT5M', kind = 'fallback', model_name = '', outcome = 'rejected', timestamp = vim.NIL } },
          errors = { { 0, 'failed_attempts', 0, 'timestamp' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = '-PT5M',
              kind = 'fallback',
              model_name = '0',
              outcome = 'rejected',
              provider_name = vim.NIL,
              retry_after = {},
              timestamp = '2026-12-06T23:30:00-08:00',
              usage = vim.NIL,
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'retry_after' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = '1.5',
              error = '\n',
              kind = 'retry',
              model_name = 'null',
              outcome = 'error',
              provider_name = '',
              timestamp = '2026-12-06T23:30:00-08:00',
              usage = vim.NIL,
            },
            {
              duration = 'PT1.5S',
              error = 'ünïcødé',
              model_name = 'ünïcødé',
              outcome = 'rejected',
              retry_after = 0,
              timestamp = '1700000000',
              usage = {
                cost = '',
                output_audio_tokens = -2147483648,
                output_reasoning_tokens = 255,
                unmeasured_requests = 9007199254740992,
              },
            },
          },
          errors = {
            { 0, 'failed_attempts', 0, 'duration' },
            { 0, 'failed_attempts', 1, 'timestamp' },
            { 0, 'failed_attempts', 1, 'usage', 'cost' },
          },
        },
        {
          'failed_attempts',
          {
            {
              duration = '1.5',
              error = vim.NIL,
              kind = 'fallback',
              model_name = '0',
              outcome = 'error',
              provider_name = ' ',
              retry_after = vim.NIL,
              timestamp = '2026-12-06T10:00:00.123456Z',
            },
            {
              duration = '00:00:01',
              model_name = 'tab\there',
              outcome = 'rejected',
              retry_after = vim.NIL,
              timestamp = '2026-12-06T23:30:00-08:00',
              usage = {
                audio_seconds = 1e-07,
                cache_write_tokens = 9007199254740992,
                output_audio_tokens = 2147483647,
                output_tokens = 0,
              },
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'duration' }, { 0, 'failed_attempts', 1, 'duration' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'P1D',
              error = '\0\31',
              kind = 'fallback',
              model_name = 'hello world',
              outcome = 'rejected',
              retry_after = 0,
              timestamp = '2026-12-06T23:30:00-08:00',
              usage = vim.NIL,
            },
            {
              duration = '-PT5M',
              kind = 'fallback',
              model_name = '',
              outcome = 'rejected',
              timestamp = '2026-12-06T10:00:00.123456Z',
            },
            {
              duration = '-PT5M',
              kind = 'fallback',
              model_name = 'tab\there',
              outcome = 'rejected',
              provider_name = 0,
              timestamp = '2026-12-06T10:00:00.123456Z',
            },
          },
          errors = { { 0, 'failed_attempts', 2, 'provider_name' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'P1D',
              error = 'quote"back\\slash',
              model_name = 'tab\there',
              outcome = 'rejected',
              provider_name = '{"a": 1}',
              timestamp = '1970-01-01T00:00:00Z',
            },
            {
              duration = 'PT1.5S',
              kind = 'retry',
              model_name = vim.NIL,
              outcome = 'error',
              timestamp = '2026-12-06T10:00:00.123456Z',
            },
            {
              duration = 'P1D',
              kind = 'retry',
              model_name = '\0\31',
              outcome = 'rejected',
              timestamp = '2026-12-06T10:00:00Z',
              usage = vim.NIL,
            },
          },
          errors = { { 0, 'failed_attempts', 1, 'model_name' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'P1D',
              kind = 'fallback',
              model_name = true,
              outcome = 'rejected',
              provider_name = vim.NIL,
              timestamp = '2026-12-06T10:00:00+05:30',
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'model_name' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'P1DT2H',
              error = 'hello world',
              model_name = '',
              outcome = 'rejected',
              provider_name = '0',
              retry_after = 1,
              timestamp = '2026-12-06',
              usage = vim.NIL,
            },
            {
              duration = '-PT5M',
              model_name = '{"a": 1}',
              outcome = 'error',
              provider_name = '\0\31',
              retry_after = vim.NIL,
              timestamp = '2026-12-06T23:30:00-08:00',
              usage = { cache_audio_read_tokens = -1, cost = '🙂', output_audio_tokens = 2 },
            },
            {
              duration = 'PT1S',
              error = vim.NIL,
              model_name = 'quote"back\\slash',
              outcome = 'error',
              provider_name = 'ünïcødé',
              retry_after = vim.NIL,
              timestamp = '2026-12-06T10:00:00Z',
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'timestamp' }, { 0, 'failed_attempts', 1, 'usage', 'cost' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'P1DT2H',
              error = vim.NIL,
              kind = 'no-such-kind',
              model_name = '{"a": 1}',
              outcome = 'rejected',
              provider_name = vim.NIL,
              timestamp = '2026-12-06T10:00:00.123456Z',
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'kind' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'P1DT2H',
              error = vim.NIL,
              kind = 'retry',
              model_name = 'null',
              outcome = 'rejected',
              retry_after = 2,
              timestamp = '2026-12-06T10:00:00Z',
              usage = {
                audio_seconds = -1,
                cache_audio_read_tokens = 2147483647,
                cache_read_tokens = 7,
                cache_write_tokens = 255,
                cost = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                input_tokens = -1,
                output_audio_tokens = 2147483647,
                output_reasoning_tokens = 2147483647,
                unmeasured_requests = 0,
              },
            },
            {
              duration = 'PT1S',
              error = '',
              kind = 'fallback',
              model_name = 'quote"back\\slash',
              outcome = 'rejected',
              retry_after = 0.5,
              timestamp = '2026-12-06',
              usage = {
                cache_audio_read_tokens = 7,
                cost = vim.NIL,
                details = vim.empty_dict(),
                input_tokens = 7,
                output_reasoning_tokens = -1,
                output_tokens = 7,
              },
            },
            {
              duration = 'P1D',
              model_name = '{"a": 1}',
              outcome = 'rejected',
              provider_name = '\0\31',
              timestamp = '1970-01-01T00:00:00Z',
              usage = vim.NIL,
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'usage', 'cost' }, { 0, 'failed_attempts', 1, 'timestamp' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'P1DT2H',
              kind = 'fallback',
              model_name = 'tab\there',
              outcome = 'error',
              retry_after = 1,
              timestamp = '2026-12-06T10:00:00.123456Z',
              usage = { audio_seconds = 0, output_tokens = 0, unmeasured_requests = 2 },
            },
            {
              duration = 'PT1S',
              error = 1,
              kind = 'retry',
              model_name = '🙂',
              outcome = 'error',
              provider_name = '{"a": 1}',
              timestamp = '2026-12-06T10:00:00Z',
            },
          },
          errors = { { 0, 'failed_attempts', 1, 'error' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1.5S',
              error = vim.NIL,
              kind = 'fallback',
              model_name = '',
              outcome = 'rejected',
              provider_name = vim.NIL,
              timestamp = '2026-12-06T10:00:00.123456Z',
              usage = {
                cache_write_tokens = 7,
                cost = 'ünïcødé',
                details = vim.empty_dict(),
                input_audio_tokens = -1,
                output_tokens = 2147483647,
              },
            },
            {
              duration = 'PT1.5S',
              error = '\0\31',
              model_name = '\0\31',
              outcome = 'rejected',
              provider_name = 'quote"back\\slash',
              retry_after = vim.NIL,
              timestamp = '2026-12-06T10:00:00+05:30',
            },
            {
              duration = '1.5',
              error = vim.NIL,
              kind = 'retry',
              model_name = '\0\31',
              outcome = 'rejected',
              retry_after = 1.5,
              timestamp = '2026-12-06T10:00:00.123456Z',
              usage = vim.NIL,
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'usage', 'cost' }, { 0, 'failed_attempts', 2, 'duration' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1.5S',
              error = vim.NIL,
              kind = 'fallback',
              model_name = 'tab\there',
              outcome = 1,
              retry_after = vim.NIL,
              timestamp = '2026-12-06T23:30:00-08:00',
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'outcome' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1.5S',
              error = vim.NIL,
              kind = 'retry',
              model_name = '🙂',
              outcome = 'error',
              retry_after = -1,
              timestamp = '1970-01-01T00:00:00Z',
            },
            {
              duration = '00:00:01',
              error = vim.NIL,
              kind = 'fallback',
              model_name = 'hello world',
              outcome = 'error',
              provider_name = '0',
              timestamp = '2026-12-06',
              usage = vim.NIL,
            },
            {
              duration = 'P1DT2H',
              model_name = 'ünïcødé',
              outcome = 'rejected',
              provider_name = 'ünïcødé',
              retry_after = 1e+16,
              timestamp = '2026-12-06T10:00:00.5+00:00',
            },
          },
          errors = { { 0, 'failed_attempts', 1, 'duration' }, { 0, 'failed_attempts', 1, 'timestamp' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1.5S',
              error = vim.NIL,
              kind = 'retry',
              model_name = '🙂',
              outcome = 'error',
              retry_after = 1,
              timestamp = '2026-12-06T10:00:00+05:30',
            },
            {
              duration = 'P1DT2H',
              error = vim.NIL,
              kind = '1',
              model_name = 'quote"back\\slash',
              outcome = 'error',
              provider_name = vim.NIL,
              retry_after = vim.NIL,
              timestamp = '2026-12-06T10:00:00.123456Z',
              usage = {
                cache_audio_read_tokens = 2,
                cost = vim.NIL,
                details = vim.empty_dict(),
                input_audio_tokens = -9007199254740992,
                input_tokens = 0,
              },
            },
          },
          errors = { { 0, 'failed_attempts', 1, 'kind' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1.5S',
              model_name = '{"a": 1}',
              outcome = 'error',
              timestamp = '2026-12-06T10:00:00.5+00:00',
            },
            {
              duration = '00:00:01',
              kind = 'fallback',
              model_name = 'hello world',
              outcome = 'error',
              provider_name = vim.NIL,
              timestamp = '2026-12-06T10:00:00.5+00:00',
              usage = vim.NIL,
            },
          },
          errors = { { 0, 'failed_attempts', 1, 'duration' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1S',
              error = '🙂',
              model_name = '',
              outcome = 'error',
              provider_name = '🙂',
              timestamp = '2026-12-06T10:00:00+05:30',
              usage = vim.NIL,
            },
            {
              duration = 'P1DT2H',
              kind = 'retry',
              model_name = '日本語',
              outcome = 'rejected',
              timestamp = '2026-12-06T10:00:00.123456Z',
              usage = vim.NIL,
            },
            {
              duration = 'PT1.5S',
              error = '\0\31',
              kind = 'no-such-kind',
              model_name = 'tab\there',
              outcome = 'rejected',
              provider_name = vim.NIL,
              timestamp = '1970-01-01T00:00:00Z',
              usage = vim.NIL,
            },
          },
          errors = { { 0, 'failed_attempts', 2, 'kind' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1S',
              error = 'a',
              model_name = '0',
              outcome = 'rejected',
              retry_after = vim.NIL,
              timestamp = '2026-12-06T10:00:00+05:30',
            },
            {
              duration = 'P1DT2H',
              error = vim.NIL,
              model_name = '\n',
              outcome = 'error',
              retry_after = 0,
              timestamp = '2026-12-06T10:00:00+05:30',
            },
            {
              duration = 'PT1.5S',
              model_name = ' ',
              outcome = 'rejected',
              provider_name = vim.NIL,
              retry_after = vim.NIL,
              timestamp = '1700000000',
              usage = {
                audio_seconds = 1e-07,
                cache_audio_read_tokens = -9007199254740992,
                cache_write_tokens = 255,
                details = vim.empty_dict(),
                input_audio_tokens = 2147483647,
                input_tokens = 0,
              },
            },
          },
          errors = { { 0, 'failed_attempts', 2, 'timestamp' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1S',
              error = vim.NIL,
              kind = 'fallback',
              model_name = '',
              outcome = 'error',
              provider_name = '🙂',
              retry_after = vim.NIL,
              timestamp = '1970-01-01T00:00:00Z',
            },
            {
              duration = 'PT1.5S',
              error = '🙂',
              kind = 'retry',
              model_name = '日本語',
              outcome = 'error',
              provider_name = true,
              retry_after = 0,
              timestamp = '2026-12-06T10:00:00Z',
              usage = vim.NIL,
            },
            {
              duration = 'PT1.5S',
              error = vim.NIL,
              kind = 'retry',
              model_name = 'ünïcødé',
              outcome = 'error',
              provider_name = vim.NIL,
              retry_after = 0.5,
              timestamp = '2026-12-06T10:00:00.123456Z',
            },
          },
          errors = { { 0, 'failed_attempts', 1, 'provider_name' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1S',
              error = vim.NIL,
              kind = 'fallback',
              model_name = 'tab\there',
              outcome = 'rejected',
              provider_name = vim.empty_dict(),
              retry_after = vim.NIL,
              timestamp = '2026-12-06T10:00:00+05:30',
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'provider_name' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1S',
              error = vim.NIL,
              kind = 'retry',
              model_name = 'ünïcødé',
              outcome = 'error',
              timestamp = '2026-12-06T10:00:00Z',
              usage = 123,
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'usage' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = 'PT1S',
              model_name = '0',
              outcome = 'rejected',
              timestamp = '2026-12-06T10:00:00Z',
              usage = {
                cache_read_tokens = 1,
                cache_write_1h_tokens = 2,
                cache_write_tokens = 2147483647,
                cost = vim.NIL,
                details = vim.empty_dict(),
                input_audio_tokens = 0,
                input_tokens = -9007199254740992,
                output_audio_tokens = -1,
                output_reasoning_tokens = -2147483648,
                output_tokens = 2,
                unmeasured_requests = 7,
              },
            },
            {
              duration = '-PT5M',
              kind = 'retry',
              model_name = '{"a": 1}',
              outcome = 'error',
              provider_name = 'hello world',
              retry_after = vim.NIL,
              timestamp = '1700000000',
              usage = vim.NIL,
            },
          },
          errors = { { 0, 'failed_attempts', 1, 'timestamp' } },
        },
        {
          'failed_attempts',
          {
            {
              duration = vim.empty_dict(),
              kind = 'fallback',
              model_name = 'a',
              outcome = 'rejected',
              timestamp = '2026-12-06T10:00:00Z',
            },
          },
          errors = { { 0, 'failed_attempts', 0, 'duration' } },
        },
        { 'failed_attempts', true, errors = { { 0, 'failed_attempts' } } },
        { 'failed_attempts', vim.empty_dict(), errors = { { 0, 'failed_attempts' } } },
        { 'finish_reason', '1', errors = { { 0, 'finish_reason' } } },
        { 'finish_reason', 1, errors = { { 0, 'finish_reason' } } },
        { 'finish_reason', {}, errors = { { 0, 'finish_reason' } } },
        { 'finish_reason', true, errors = { { 0, 'finish_reason' } } },
        { 'finish_reason', vim.empty_dict(), errors = { { 0, 'finish_reason' } } },
        { 'history_digest', 1, errors = { { 0, 'history_digest' } } },
        { 'history_digest', {}, errors = { { 0, 'history_digest' } } },
        { 'history_digest', true, errors = { { 0, 'history_digest' } } },
        { 'history_digest', vim.empty_dict(), errors = { { 0, 'history_digest' } } },
        { 'metadata', 'true', errors = { { 0, 'metadata' } } },
        { 'metadata', 123, errors = { { 0, 'metadata' } } },
        { 'metadata', {}, errors = { { 0, 'metadata' } } },
        { 'metadata', true, errors = { { 0, 'metadata' } } },
        { 'model_id', 123, errors = { { 0, 'model_id' } } },
        { 'model_id', {}, errors = { { 0, 'model_id' } } },
        { 'model_id', true, errors = { { 0, 'model_id' } } },
        { 'model_id', vim.empty_dict(), errors = { { 0, 'model_id' } } },
        { 'model_name', 1, errors = { { 0, 'model_name' } } },
        { 'model_name', {}, errors = { { 0, 'model_name' } } },
        { 'model_name', true, errors = { { 0, 'model_name' } } },
        { 'model_name', vim.empty_dict(), errors = { { 0, 'model_name' } } },
        { 'pricing_provider', 1, errors = { { 0, 'pricing_provider' } } },
        { 'pricing_provider', {}, errors = { { 0, 'pricing_provider' } } },
        { 'pricing_provider', true, errors = { { 0, 'pricing_provider' } } },
        { 'pricing_provider', vim.empty_dict(), errors = { { 0, 'pricing_provider' } } },
        { 'provider_details', 'true', errors = { { 0, 'provider_details' } } },
        { 'provider_details', 123, errors = { { 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'provider_details' } } },
        { 'provider_name', 1, errors = { { 0, 'provider_name' } } },
        { 'provider_name', {}, errors = { { 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'provider_name' } } },
        { 'provider_response_id', 1, errors = { { 0, 'provider_response_id' } } },
        { 'provider_response_id', {}, errors = { { 0, 'provider_response_id' } } },
        { 'provider_response_id', true, errors = { { 0, 'provider_response_id' } } },
        { 'provider_response_id', vim.empty_dict(), errors = { { 0, 'provider_response_id' } } },
        { 'provider_url', 123, errors = { { 0, 'provider_url' } } },
        { 'provider_url', {}, errors = { { 0, 'provider_url' } } },
        { 'provider_url', true, errors = { { 0, 'provider_url' } } },
        { 'provider_url', vim.empty_dict(), errors = { { 0, 'provider_url' } } },
        { 'request_timestamp', '2026-12-06', errors = { { 0, 'request_timestamp' } } },
        { 'request_timestamp', 0, errors = { { 0, 'request_timestamp' } } },
        { 'request_timestamp', {}, errors = { { 0, 'request_timestamp' } } },
        { 'request_timestamp', true, errors = { { 0, 'request_timestamp' } } },
        { 'request_timestamp', vim.empty_dict(), errors = { { 0, 'request_timestamp' } } },
        { 'run_id', 1, errors = { { 0, 'run_id' } } },
        { 'run_id', {}, errors = { { 0, 'run_id' } } },
        { 'run_id', true, errors = { { 0, 'run_id' } } },
        { 'run_id', vim.empty_dict(), errors = { { 0, 'run_id' } } },
        { 'state', '1', errors = { { 0, 'state' } } },
        { 'state', 1, errors = { { 0, 'state' } } },
        { 'state', {}, errors = { { 0, 'state' } } },
        { 'state', vim.NIL, errors = { { 0, 'state' } } },
        { 'state', true, errors = { { 0, 'state' } } },
        { 'state', vim.empty_dict(), errors = { { 0, 'state' } } },
        { 'timestamp', '1700000000', errors = { { 0, 'timestamp' } } },
        { 'timestamp', 0, errors = { { 0, 'timestamp' } } },
        { 'timestamp', {}, errors = { { 0, 'timestamp' } } },
        { 'timestamp', vim.NIL, errors = { { 0, 'timestamp' } } },
        { 'timestamp', true, errors = { { 0, 'timestamp' } } },
        { 'timestamp', vim.empty_dict(), errors = { { 0, 'timestamp' } } },
        { 'usage', 'true', errors = { { 0, 'usage' } } },
        { 'usage', 1, errors = { { 0, 'usage' } } },
        { 'usage', {}, errors = { { 0, 'usage' } } },
        { 'usage', vim.NIL, errors = { { 0, 'usage' } } },
        { 'usage', true, errors = { { 0, 'usage' } } },
        {
          'usage',
          {
            audio_seconds = 0,
            cache_write_1h_tokens = 0,
            cost = 'quote"back\\slash',
            output_tokens = 9007199254740992,
          },
          errors = { { 0, 'usage', 'cost' } },
        },
        { 'workspace_ref', 'true', errors = { { 0, 'workspace_ref' } } },
        { 'workspace_ref', 123, errors = { { 0, 'workspace_ref' } } },
        { 'workspace_ref', {}, errors = { { 0, 'workspace_ref' } } },
        { 'workspace_ref', true, errors = { { 0, 'workspace_ref' } } },
      }) do
        check_envelope('response', example)
      end
    end)
  end)

  describe('response capability-load-call', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'args', ' ' },
        { 'args', vim.NIL },
        { 'args', { id = '0' } },
        { 'id', '' },
        { 'id', 'a' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { [''] = vim.empty_dict(), kind = 'a' } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', '0' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'tool_call_id', ' ' },
        { 'tool_call_id', '' },
        { 'tool_kind', 'capability-load' },
        { 'tool_name', 'load_capability', changes = {} },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
      }) do
        check_block('response', 'capability-load-call', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'id', 0, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'id' } } },
        { 'provider_details', 0, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'tool_call_id', {}, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', true, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', {}, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('response', 'capability-load-call', example)
      end
    end)

    it('handles each required field being absent', function()
      for _, example in ipairs({
        { missing = 'args', changes = { args = vim.NIL } },
      }) do
        check_block('response', 'capability-load-call', example)
      end
    end)
  end)

  describe('response compaction', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', ' ' },
        { 'content', vim.NIL, changes = {} },
        { 'id', ' ' },
        { 'id', vim.NIL, changes = {} },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { kind = ' ', type = -1 } },
        { 'metadata', vim.empty_dict() },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { b = ' ' } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', '' },
        { 'provider_name', '0' },
        { 'provider_name', vim.NIL, changes = {} },
      }) do
        check_block('response', 'compaction', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'metadata', {}, errors = { { 0, 'blocks', 0, 'metadata' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 1, errors = { { 0, 'blocks', 0, 'provider_name' } } },
      }) do
        check_block('response', 'compaction', example)
      end
    end)
  end)

  describe('response file', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', { data = '', identifier = '0', kind = 'binary', media_type = '\n' } },
        {
          'content',
          { data = 'YQ==', media_type = 'text/csv' },
          changes = { content = { data = 'YQ==', identifier = '86f7e4', kind = 'binary', media_type = 'text/csv' } },
        },
        { 'id', ' ' },
        { 'id', '' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { b = '0' } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('response', 'file', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'content', 'x', errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', 1, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', {}, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        {
          'content',
          { data = '', kind = 'x', media_type = 'text/html' },
          errors = { { 0, 'blocks', 0, 'content', 'kind' } },
        },
        {
          'content',
          {
            data = '-_--',
            identifier = vim.empty_dict(),
            kind = 'binary',
            media_type = 'image/png',
            vendor_metadata = vim.NIL,
          },
          errors = { { 0, 'blocks', 0, 'content', 'identifier' } },
        },
        {
          'content',
          { data = 'YWJj', kind = 'binary', media_type = 'audio/mpeg', vendor_metadata = {} },
          errors = { { 0, 'blocks', 0, 'content', 'vendor_metadata' } },
        },
        {
          'content',
          { data = 'YWJj', kind = 'binary', media_type = 0 },
          errors = { { 0, 'blocks', 0, 'content', 'media_type' } },
        },
        {
          'content',
          { data = true, identifier = 'a', kind = 'binary', media_type = 'audio/mpeg' },
          errors = { { 0, 'blocks', 0, 'content', 'data' } },
        },
        { 'id', 1, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'id' } } },
        { 'provider_details', 'true', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', 0, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 0, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
      }) do
        check_block('response', 'file', example)
      end
    end)
  end)

  describe('response native-tool-call', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'args', ' ' },
        { 'args', '' },
        { 'args', vim.NIL, changes = {} },
        { 'args', { a = {} } },
        { 'args', vim.empty_dict() },
        { 'id', ' ' },
        { 'id', '' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { value = 2 } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', '' },
        { 'provider_name', '0' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'tool_call_id', ' ' },
        { 'tool_call_id', '' },
        { 'tool_kind', ' ' },
        { 'tool_kind', '' },
        { 'tool_kind', vim.NIL, changes = {} },
        { 'tool_name', ' ' },
        { 'tool_name', '' },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
      }) do
        check_block('response', 'native-tool-call', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'args', 0, errors = { { 0, 'blocks', 0, 'args' } } },
        { 'args', {}, errors = { { 0, 'blocks', 0, 'args' } } },
        { 'args', true, errors = { { 0, 'blocks', 0, 'args' } } },
        { 'id', 1, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'id' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'tool_kind', 1, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', {}, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', true, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_name', {}, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', 123, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', {}, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('response', 'native-tool-call', example)
      end
    end)

    it('handles each required field being absent', function()
      for _, example in ipairs({
        { missing = 'tool_name', errors = { { 0, 'blocks', 0, 'tool_name' } } },
      }) do
        check_block('response', 'native-tool-call', example)
      end
    end)
  end)

  describe('response native-tool-return', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', ' ' },
        { 'content', '' },
        { 'content', 0 },
        { 'content', { 0 } },
        { 'content', {} },
        { 'content', { vim.empty_dict() }, changes = { content = { {} } } },
        { 'content', vim.NIL },
        { 'content', true },
        { 'content', { [''] = 'null' } },
        { 'content', { [''] = vim.empty_dict() }, changes = { content = { [''] = {} } } },
        { 'content', vim.empty_dict(), changes = { content = {} } },
        { 'metadata', ' ' },
        { 'metadata', '' },
        { 'metadata', 0 },
        { 'metadata', 9007199254740992 },
        { 'metadata', { 7 } },
        { 'metadata', {} },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', true },
        { 'metadata', { b = {} } },
        { 'metadata', vim.empty_dict() },
        { 'outcome', 'denied' },
        { 'outcome', 'success', changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { b = {} } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'tool_call_id', ' ' },
        { 'tool_call_id', '' },
        { 'tool_kind', ' ' },
        { 'tool_kind', '' },
        { 'tool_kind', vim.NIL, changes = {} },
        { 'tool_name', ' ' },
        { 'tool_name', '' },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('response', 'native-tool-return', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'outcome', 123, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', {}, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', vim.NIL, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', true, errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'outcome', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'outcome' } } },
        { 'provider_details', 1, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'timestamp', '1700000000', errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', {}, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.NIL, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', true, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'tool_call_id', 123, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', {}, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', true, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_kind', 123, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', {}, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', true, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_name', 123, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', {}, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', true, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', '1', errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', true, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('response', 'native-tool-return', example)
      end
    end)
  end)

  describe('response native-tool-search-call', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'args', ' ' },
        { 'args', vim.NIL, changes = {} },
        { 'args', { queries = {} } },
        { 'id', ' ' },
        { 'id', '' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { [''] = -1 } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'tool_call_id', '' },
        { 'tool_call_id', '0' },
        { 'tool_kind', 'tool-search' },
        { 'tool_name', 'tool_search', changes = {} },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('response', 'native-tool-search-call', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'provider_details', 'true', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', 1, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 1, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'tool_call_id', 1, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', {}, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', true, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_name', 1, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', true, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', '1', errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', true, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('response', 'native-tool-search-call', example)
      end
    end)
  end)

  describe('response native-tool-search-return', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', { discovered_tools = {} }, changes = {} },
        { 'content', { discovered_tools = { { name = '' } } } },
        { 'metadata', 'a' },
        { 'metadata', 0 },
        { 'metadata', { 2, true, false } },
        { 'metadata', {} },
        { 'metadata', false },
        { 'metadata', vim.NIL, changes = {} },
        { 'metadata', { a = true, kind = ' ' } },
        { 'metadata', vim.empty_dict() },
        { 'outcome', 'success', changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { kind = '🙂' } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', '0' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'timestamp', '1970-01-01T00:00:00Z' },
        { 'timestamp', '2026-12-06T10:00:00+05:30', changes = { timestamp = '2026-12-06T04:30:00Z' } },
        { 'tool_call_id', ' ' },
        { 'tool_call_id', '' },
        { 'tool_kind', 'tool-search' },
        { 'tool_name', 'tool_search', changes = {} },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
      }) do
        check_block('response', 'native-tool-search-return', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'provider_details', 'x', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 0, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'timestamp', 1, errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'timestamp', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'timestamp' } } },
        { 'tool_call_id', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'ui_visibility', 1, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', {}, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('response', 'native-tool-search-return', example)
      end
    end)
  end)

  describe('response speech', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'audio', vim.NIL, changes = {} },
        { 'audio', { data = '', identifier = 'tab\there', kind = 'binary', media_type = 'application/vnd.ms-excel' } },
        {
          'audio',
          { data = '+/++', kind = 'binary', media_type = 'hello world', vendor_metadata = vim.NIL },
          changes = { audio = { data = '+/++', identifier = 'b65898', kind = 'binary', media_type = 'hello world' } },
        },
        { 'id', '' },
        { 'id', 'null' },
        { 'id', vim.NIL, changes = {} },
        { 'interrupted_at_ms', 2 },
        { 'interrupted_at_ms', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { kind = '{"a": 1}' } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'speaker', 'assistant', changes = {} },
        {
          'timestamps',
          { { duration_ms = 0, start_ms = 2, text = '🙂' } },
          changes = { timestamps = { { duration_ms = 0, granularity = 'word', start_ms = 2, text = '🙂' } } },
        },
        { 'timestamps', vim.NIL, changes = {} },
        { 'transcript', 'null' },
        { 'transcript', vim.NIL, changes = {} },
      }) do
        check_block('response', 'speech', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'provider_details', 'true', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'speaker', 'user', errors = { { 0 } } },
      }) do
        check_block('response', 'speech', example)
      end
    end)
  end)

  describe('response text', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'citations', {} },
        { 'citations', vim.NIL, changes = {} },
        { 'content', ' ' },
        { 'content', '' },
        { 'content', 'a', changes = {} },
        { 'id', ' ' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { [''] = '\n' } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', '' },
        { 'provider_name', '0' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('response', 'text', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'citations', '1', errors = { { 0, 'blocks', 0, 'citations' } } },
        { 'citations', 0, errors = { { 0, 'blocks', 0, 'citations' } } },
        { 'citations', { { anchor = vim.NIL, sources = {} } }, errors = { { 0, 'blocks', 0, 'citations', 0 } } },
        {
          'citations',
          {
            {
              anchor = { ['end'] = 1, kind = 'marker', start = 0 },
              sources = { { document_id = vim.NIL, kind = 'document' } },
            },
          },
          errors = { { 0, 'blocks', 0, 'citations', 0, 'sources', 0 } },
        },
        {
          'citations',
          { { anchor = { ['end'] = 1, kind = 'marker', start = 9007199254740992 }, sources = {} } },
          errors = { { 0, 'blocks', 0, 'citations', 0, 'anchor' } },
        },
        {
          'citations',
          {
            {
              anchor = { ['end'] = 2, kind = 'content', start = -1 },
              sources = { { excerpts = {}, kind = 'document' }, { excerpts = {}, kind = 'web', url = ' ' } },
            },
          },
          errors = { { 0, 'blocks', 0, 'citations', 0, 'anchor' }, { 0, 'blocks', 0, 'citations', 0, 'sources', 0 } },
        },
        {
          'citations',
          { { sources = {} }, { anchor = vim.NIL, sources = {} } },
          errors = { { 0, 'blocks', 0, 'citations', 0 }, { 0, 'blocks', 0, 'citations', 1 } },
        },
        {
          'citations',
          {
            {
              sources = {
                { excerpts = {}, url = ' ' },
                { document_id = 'quote"back\\slash', kind = 'document', title = '日本語' },
              },
            },
            { sources = {} },
            {
              sources = {
                {
                  kind = 'web',
                  title = '日本語',
                  url = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                },
                { excerpts = {}, kind = 'web', url = '🙂' },
                { excerpts = {}, kind = 'document' },
              },
            },
          },
          errors = {
            { 0, 'blocks', 0, 'citations', 0, 'sources', 0 },
            { 0, 'blocks', 0, 'citations', 1 },
            { 0, 'blocks', 0, 'citations', 2, 'sources', 2 },
          },
        },
        {
          'citations',
          {
            {
              sources = {
                { excerpts = {}, url = '' },
                { kind = 'web', title = vim.NIL, url = 'tab\there' },
                { document_id = vim.NIL, kind = 'document', title = vim.NIL },
              },
            },
            {
              anchor = vim.NIL,
              sources = {
                { kind = 'document' },
                { excerpts = {}, kind = 'document', title = 'ünïcødé' },
                { document_id = 'hello world', kind = 'document' },
              },
            },
            {
              sources = {
                { kind = 'web', title = vim.NIL, url = '\0\31' },
                { excerpts = {}, kind = 'web', url = '日本語' },
                { excerpts = {}, kind = 'web', url = ' ' },
              },
            },
          },
          errors = {
            { 0, 'blocks', 0, 'citations', 0, 'sources', 0 },
            { 0, 'blocks', 0, 'citations', 0, 'sources', 2 },
            { 0, 'blocks', 0, 'citations', 1, 'sources', 0 },
          },
        },
        { 'citations', true, errors = { { 0, 'blocks', 0, 'citations' } } },
        { 'citations', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'citations' } } },
        { 'content', 1, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', {}, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'content' } } },
        { 'id', 1, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'id' } } },
        { 'provider_details', 'x', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', 1, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 1, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
      }) do
        check_block('response', 'text', example)
      end
    end)
  end)

  describe('response thinking', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'content', ' ' },
        { 'content', '' },
        { 'content', 'a', changes = {} },
        { 'id', ' ' },
        { 'id', '' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { a = 2 } },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'signature', ' ' },
        { 'signature', '' },
        { 'signature', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('response', 'thinking', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'content', 0, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', {}, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.NIL, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', true, errors = { { 0, 'blocks', 0, 'content' } } },
        { 'content', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'content' } } },
        { 'id', 1, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', {}, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'id' } } },
        { 'provider_details', 'true', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', 1, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', true, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 1, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'signature', 123, errors = { { 0, 'blocks', 0, 'signature' } } },
        { 'signature', {}, errors = { { 0, 'blocks', 0, 'signature' } } },
        { 'signature', true, errors = { { 0, 'blocks', 0, 'signature' } } },
        { 'signature', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'signature' } } },
      }) do
        check_block('response', 'thinking', example)
      end
    end)
  end)

  describe('response tool-call', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'args', ' ' },
        { 'args', '' },
        { 'args', vim.NIL, changes = {} },
        { 'args', { kind = ' ' } },
        { 'args', vim.empty_dict() },
        { 'id', ' ' },
        { 'id', '' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { b = vim.empty_dict() } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'tool_call_id', ' ' },
        { 'tool_call_id', '' },
        { 'tool_kind', ' ' },
        { 'tool_kind', '' },
        { 'tool_kind', vim.NIL, changes = {} },
        { 'tool_name', ' ' },
        { 'tool_name', '' },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
      }) do
        check_block('response', 'tool-call', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'args', true, errors = { { 0, 'blocks', 0, 'args' } } },
        { 'provider_details', 'x', errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_details', {}, errors = { { 0, 'blocks', 0, 'provider_details' } } },
        { 'provider_name', 1, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', true, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'tool_call_id', 123, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_call_id', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_call_id' } } },
        { 'tool_kind', 1, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', {}, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', true, errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_kind', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'tool_kind' } } },
        { 'tool_name', {}, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', vim.NIL, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', '1', errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', 0, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('response', 'tool-call', example)
      end
    end)

    it('handles each required field being absent', function()
      for _, example in ipairs({
        { missing = 'tool_name', errors = { { 0, 'blocks', 0, 'tool_name' } } },
      }) do
        check_block('response', 'tool-call', example)
      end
    end)
  end)

  describe('response tool-search-call', function()
    it('accepts and dumps these field values', function()
      for _, example in ipairs({
        { 'args', 'null' },
        { 'args', vim.NIL, changes = {} },
        { 'args', { queries = {} } },
        { 'id', '' },
        { 'id', '0' },
        { 'id', vim.NIL, changes = {} },
        { 'provider_details', vim.NIL, changes = {} },
        { 'provider_details', { a = vim.NIL, kind = ' ' } },
        { 'provider_details', vim.empty_dict() },
        { 'provider_name', ' ' },
        { 'provider_name', '' },
        { 'provider_name', vim.NIL, changes = {} },
        { 'tool_call_id', '' },
        { 'tool_call_id', '0' },
        { 'tool_kind', 'tool-search' },
        { 'tool_name', 'search_tools', changes = {} },
        { 'ui_visibility', 'public' },
        { 'ui_visibility', vim.NIL, changes = {} },
        { 'unexpected_field', 1, changes = {} },
      }) do
        check_block('response', 'tool-search-call', example)
      end
    end)

    it('rejects these field values at their paths', function()
      for _, example in ipairs({
        { 'args', 1, errors = { { 0, 'blocks', 0, 'args' } } },
        { 'args', {}, errors = { { 0, 'blocks', 0, 'args' } } },
        { 'id', true, errors = { { 0, 'blocks', 0, 'id' } } },
        { 'provider_name', {}, errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'provider_name', vim.empty_dict(), errors = { { 0, 'blocks', 0, 'provider_name' } } },
        { 'tool_name', 123, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'tool_name', true, errors = { { 0, 'blocks', 0, 'tool_name' } } },
        { 'ui_visibility', 'x', errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
        { 'ui_visibility', true, errors = { { 0, 'blocks', 0, 'ui_visibility' } } },
      }) do
        check_block('response', 'tool-search-call', example)
      end
    end)
  end)

  it('rejects unknown block kinds at the block', function()
    for _, example in ipairs({
      { 'request', '1', { { 0, 'blocks', 0 } } },
      { 'request', 'no-such-part_kind', { { 0, 'blocks', 0 } } },
      { 'request', 'true', { { 0, 'blocks', 0 } } },
      { 'request', 'x', { { 0, 'blocks', 0 } } },
      { 'request', nil, { { 0, 'blocks', 0 } } },
      { 'response', '1', { { 0, 'blocks', 0 } } },
      { 'response', 'no-such-part_kind', { { 0, 'blocks', 0 } } },
      { 'response', 'true', { { 0, 'blocks', 0 } } },
      { 'response', 'x', { { 0, 'blocks', 0 } } },
      { 'response', nil, { { 0, 'blocks', 0 } } },
    }) do
      local _, errors = load_messages({ { kind = example[1], blocks = { { block_kind = example[2] } } } })

      eq(example[3], errors)
    end
  end)
end)
