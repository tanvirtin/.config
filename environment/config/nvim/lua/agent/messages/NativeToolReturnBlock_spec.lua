local messages = require('agent.messages')

local eq = assert.are.same

local function load_block(value)
  local text = vim.json.encode({ { kind = 'response', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.NativeToolReturnBlock:', function()
  it('keeps provider fields and never dumps a retry', function()
    local dumped = load_block({
      block_kind = 'native-tool-return',
      tool_name = 'web_search',
      content = 'done',
      provider_name = 'anthropic',
      provider_details = { id = 'x' },
      retry = { cause = 'model_retry' },
    })

    eq({ 'anthropic', { id = 'x' }, nil }, { dumped.provider_name, dumped.provider_details, dumped.retry })
  end)

  it('types binary content and derives its identifier', function()
    local dumped = load_block({
      block_kind = 'native-tool-return',
      tool_name = 'screenshot',
      content = { kind = 'binary', data = 'bnVsbA==', media_type = 'image/png' },
    })

    eq({ 'binary', 'image/png' }, { dumped.content.kind, dumped.content.media_type })
    assert.is_string(dumped.content.identifier)
  end)

  it('keeps other content as it was sent', function()
    eq({ a = 1 }, load_block({ block_kind = 'native-tool-return', tool_name = 'x', content = { a = 1 } }).content)
  end)
end)
