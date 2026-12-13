local messages = require('agent.messages')

local eq = assert.are.same

local function load_block(value)
  local text = vim.json.encode({ { kind = 'request', blocks = { value } } })

  return messages.dump(assert(messages.load_json(text)))[1].blocks[1]
end

describe('agent.messages.ToolSearchReturnBlock:', function()
  it('defaults the tool name to search_tools and keeps the local retry', function()
    local dumped = load_block({
      block_kind = 'tool-search-return',
      tool_kind = 'tool-search',
      content = { discovered_tools = { { name = 'git_log' } } },
      retry = { cause = 'model_retry' },
    })

    eq({ 'search_tools', 'model_retry' }, { dumped.tool_name, dumped.retry.cause })
  end)

  it('dumps typed content without an absent message', function()
    eq(
      { discovered_tools = { { name = 'git_log' } } },
      load_block({ block_kind = 'tool-search-return', content = { discovered_tools = { { name = 'git_log' } } } }).content
    )
  end)

  it('requires content', function()
    assert.is_nil(messages.load_json(vim.json.encode({
      { kind = 'request', blocks = { { block_kind = 'tool-search-return', content = vim.NIL } } },
    })))
  end)
end)
