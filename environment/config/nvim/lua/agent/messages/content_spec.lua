local content = require('agent.messages.content')
local schema = require('agent.schema')

local eq = assert.are.same

local function load(descriptor, text)
  return schema.load(descriptor, vim.json.decode(text))
end

local function load_and_dump(descriptor, text)
  return schema.dump(descriptor, (load(descriptor, text)))
end

describe('agent.messages.content:', function()
  it('picks a typed item by its kind and fills in the computed media fields', function()
    local dumped = load_and_dump(content.user, '{"kind":"image-url","url":"https://x/a.png"}')

    eq('image/png', dumped.media_type)
    eq(6, #dumped.identifier)
    eq(false, dumped.force_download)
  end)

  it('dumps no media type for a url it cannot place, and keeps a given one', function()
    eq(nil, load_and_dump(content.user, '{"kind":"audio-url","url":"nothing"}').media_type)
    eq('x', load_and_dump(content.user, '{"kind":"audio-url","url":"nothing","media_type":"x"}').media_type)
  end)

  it('infers a video media type for a youtube host', function()
    eq('video/mp4', load_and_dump(content.user, '{"kind":"video-url","url":"https://youtu.be/abc"}').media_type)
  end)

  it('decodes binary data and encodes it back', function()
    local item = load(content.user, '{"kind":"binary","data":"aGk=","media_type":"text/plain"}')

    eq('hi', item.data)
    eq('aGk=', schema.dump(content.user, item).data)
  end)

  it('falls back to an octet stream for an uploaded file it cannot place', function()
    local dumped = load_and_dump(content.user, '{"kind":"uploaded-file","file_id":"abc","provider_name":"openai"}')

    eq('application/octet-stream', dumped.media_type)
  end)

  it('requires the kind of every typed item, with no inference from the other keys', function()
    assert.is_nil(load(content.user, '{"url":"x"}'))
    assert.is_nil(load(content.user, '{"content":"x"}'))
    eq('text-content', load_and_dump(content.user, '{"kind":"text-content","content":"x"}').kind)
    eq({ kind = 'cache-point', ttl = '5m' }, load_and_dump(content.user, '{"kind":"cache-point"}'))
  end)

  it('renders structured content that has no text, as compact json with sorted keys', function()
    local dumped = load_and_dump(content.user, '{"kind":"structured-content","value":"<a>","tag":"state"}')

    eq('<state>"<a>"</state>', dumped.content)
  end)

  it('renders structured content as xml on request', function()
    local dumped = load_and_dump(content.user, '{"kind":"structured-content","value":{"a":1},"format":"xml","tag":"s"}')

    eq('<s>\n  <a>1</a>\n</s>', dumped.content)
  end)

  it('keeps given text for structured content, whatever the format says', function()
    local dumped =
      load_and_dump(content.user, '{"kind":"structured-content","value":1,"content":"kept","format":"xml"}')

    eq('kept', dumped.content)
  end)

  it('rejects structured content that renders to nothing useful, and an unknown format', function()
    assert.is_nil(load(content.user, '{"kind":"structured-content","value":1,"tag":"system"}'))
    assert.is_nil(load(content.user, '{"kind":"structured-content","value":1,"format":"yaml"}'))
  end)

  it('reports the paths of the arm that got furthest for an item nothing accepts', function()
    local _, errors = load(schema.list(content.user), '[{"kind":"cache-point","ttl":[]}]')

    eq({ { 0, 'ttl' } }, errors)
  end)

  it('renders structured values with the keys sorted at every depth', function()
    local json =
      load_and_dump(content.user, '{"kind":"structured-content","value":{"b":1,"a":{"d":[true,null],"c":"é&"}}}')
    local xml =
      load_and_dump(content.user, '{"kind":"structured-content","value":{"b":1,"a":[true,null]},"format":"xml"}')

    eq('{"a":{"c":"é&","d":[true,null]},"b":1}', json.content)
    eq('<a>\n  <item>True</item>\n  <item>null</item>\n</a>\n<b>1</b>', xml.content)
  end)

  it('converts the binary values nested inside tool return content and leaves the rest alone', function()
    local value =
      load(content.tool_value, '{"a":[{"kind":"binary","data":"aGk=","media_type":"text/plain"},{"kind":"other"}]}')

    eq('hi', value.a[1].data)
    eq({
      a = { { kind = 'binary', data = 'aGk=', media_type = 'text/plain', identifier = 'c22b5f' }, { kind = 'other' } },
    }, schema.dump(content.tool_value, value))
    eq('x', load(content.tool_value, '{"kind":"binary","data":"!!","x":"x"}').x)
  end)
end)
