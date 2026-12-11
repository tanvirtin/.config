local schema = require('agent.schema')
local messages = require('agent.messages')

local eq = assert.are.same

local function load(descriptor, text)
  return schema.load(descriptor, vim.json.decode(text, { luanil = { object = false, array = false } }))
end

describe('agent.messages.SpeechBlock:', function()
  it('loads speech for either speaker in a request and in a response', function()
    eq('user', load(messages.unions.request, '{"block_kind":"speech","speaker":"user","transcript":"hi"}').speaker)
    eq('assistant', load(messages.unions.response, '{"block_kind":"speech","speaker":"assistant"}').speaker)
  end)

  it('rejects a speaker that is neither the user nor the assistant', function()
    assert.is_nil(load(messages.unions.request, '{"block_kind":"speech","speaker":"system"}'))
  end)

  it('keeps the interruption point and the timed words', function()
    local block = load(
      messages.unions.response,
      '{"block_kind":"speech","speaker":"assistant","interrupted_at_ms":4,"timestamps":[{"text":"hello","start_ms":0,"duration_ms":300}]}'
    )

    eq(4, block.interrupted_at_ms)
    eq({ text = 'hello', start_ms = 0, duration_ms = 300, granularity = 'word' }, block.timestamps[1])
  end)

  it('keeps the audio as binary content', function()
    local block = load(
      messages.unions.response,
      '{"block_kind":"speech","speaker":"assistant","audio":{"data":"aGk=","media_type":"audio/ogg"}}'
    )

    eq('hi', block.audio.data)
    eq('binary', block.audio.kind)
  end)

  it('dumps the block tag and speaker', function()
    local dumped =
      schema.dump(messages.unions.request, load(messages.unions.request, '{"block_kind":"speech","speaker":"user"}'))

    eq('speech', dumped.block_kind)
    eq('user', dumped.speaker)
  end)
end)
