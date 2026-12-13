local messages = require('agent.messages')

local eq = assert.are.same

local function load_and_dump(blocks_json)
  local history = messages.load_json('[{"kind":"request","blocks":' .. blocks_json .. '}]')

  return history and messages.dump(history)[1].blocks
end

describe('agent.messages.instruction_blocks:', function()
  it('renders an instruction id as the string it persists as', function()
    local blocks = load_and_dump(
      '[{"id":{"source":{"kind":"toolset","id":"weather"},"name":"limits"},"content":null,"block_kind":"instruction-delta"}]'
    )

    eq('toolset:weather:limits', blocks[1].id)
  end)

  it('reads an id string back into its source and name', function()
    local history = messages.load_json(
      '[{"kind":"request","blocks":[{"id":"capability:budget:remaining","content":"x","block_kind":"instruction-delta"}]}]'
    )
    local id = history[1].blocks[1].id

    eq('capability', id.source.kind)
    eq('budget', id.source.id)
    eq('remaining', id.name)
  end)

  it('reads an id of an unknown namespace as unaddressable', function()
    eq(vim.NIL, load_and_dump('[{"id":"mystery:a","content":"x","block_kind":"instruction-delta"}]')[1].id)
    eq(
      vim.NIL,
      load_and_dump('[{"id":{"source":{"kind":"mystery"}},"content":"x","block_kind":"instruction-delta"}]')[1].id
    )
  end)

  it('keeps digests apart from full instructions inside a baseline', function()
    local blocks = load_and_dump(
      '[{"instructions":[{"content":"a","block_kind":"instruction"},{"content_hash":"h","block_kind":"instruction-digest"}],"block_kind":"instruction-baseline"}]'
    )

    eq('instruction', blocks[1].instructions[1].block_kind)
    eq('instruction-digest', blocks[1].instructions[2].block_kind)
  end)

  it('drops unknown settings keys and a null thinking effort', function()
    eq(
      vim.empty_dict(),
      load_and_dump('[{"settings":{"thinking":null,"x":1},"block_kind":"model-settings-delta"}]')[1].settings
    )
    eq(
      { thinking = 'high' },
      load_and_dump('[{"settings":{"thinking":"high"},"block_kind":"model-settings-delta"}]')[1].settings
    )
  end)

  it('takes the tools of an availability delta under their own name only', function()
    eq({ 'a' }, load_and_dump('[{"tools_added":["a"],"block_kind":"tool-availability-delta"}]')[1].tools_added)
    eq({}, load_and_dump('[{"added":["a"],"block_kind":"tool-availability-delta"}]')[1].tools_added)
  end)

  it('requires the tag of an id source and of a baseline entry, reporting the first arm', function()
    local _, source = messages.load_json(
      '[{"kind":"request","blocks":[{"id":{"source":{"id":"a"}},"content":null,"block_kind":"instruction-delta"}]}]'
    )
    local _, entry = messages.load_json(
      '[{"kind":"request","blocks":[{"instructions":[{"content":"a"}],"block_kind":"instruction-baseline"}]}]'
    )
    local _, unknown = messages.load_json(
      '[{"kind":"request","blocks":[{"instructions":[{"content_hash":"h","block_kind":"x"}],"block_kind":"instruction-baseline"}]}]'
    )

    eq({ { 0, 'blocks', 0, 'id', 'source' } }, source)
    eq({ { 0, 'blocks', 0, 'instructions', 0 } }, entry)
    eq(
      { { 0, 'blocks', 0, 'instructions', 0, 'block_kind' }, { 0, 'blocks', 0, 'instructions', 0, 'content' } },
      unknown
    )
  end)

  it('rejects an unknown thinking effort', function()
    eq(nil, load_and_dump('[{"settings":{"thinking":"loud"},"block_kind":"model-settings-delta"}]'))
  end)
end)
