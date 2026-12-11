local xml = require('agent.messages.xml')

local eq = assert.are.same

describe('agent.messages.xml:', function()
  it('wraps a mapping in the root tag, one child per key, sorted', function()
    eq('<user>\n  <height>6</height>\n  <name>John</name>\n</user>', xml.format({ name = 'John', height = 6 }, 'user'))
  end)

  it('writes a key that is not a name as an item attribute', function()
    eq('<null>\n  <item key="x y">a</item>\n</null>', xml.format({ ['x y'] = 'a' }, 'null'))
  end)

  it('escapes text and attributes', function()
    eq('<a>&lt;b&gt; &amp;</a>', xml.format('<b> &', 'a'))
    eq('<a>\n  <item key="&quot;q&quot;&#10;">1</item>\n</a>', xml.format({ ['"q"\n'] = 1 }, 'a'))
  end)

  it('uses item for list entries, null for nil and capitalised words for booleans', function()
    eq('<a>\n  <item>True</item>\n  <item>null</item>\n  <item>x</item>\n</a>', xml.format({ true, vim.NIL, 'x' }, 'a'))
  end)

  it('self closes an empty container', function()
    eq('<a />', xml.format({}, 'a'))
  end)

  it('leaves out the root when none is given and the value is a container', function()
    eq('<item>1</item>\n<item>2</item>', xml.format({ 1, 2 }))
    eq('<item>1</item>', xml.format(1))
  end)

  it('sorts the keys at every depth', function()
    local doc = vim.json.decode('{"z":{"y":1,"x":[{"b":1,"a":2}]},"a":0}')

    eq(
      '<r>\n  <a>0</a>\n  <z>\n    <x>\n      <item>\n        <a>2</a>\n        <b>1</b>\n      </item>\n    </x>\n    <y>1</y>\n  </z>\n</r>',
      xml.format(doc, 'r')
    )
  end)

  it('names an element after a key only when the key is an xml name, else an item with a key attribute', function()
    local doc = vim.json.decode('{"a b":1,"1a":2,"":3,"ok.name-1":4,"é":5,"a:b":6,"😀":7}')

    eq(
      table.concat({
        '<r>',
        '  <item key="">3</item>',
        '  <item key="1a">2</item>',
        '  <item key="a b">1</item>',
        '  <item key="a:b">6</item>',
        '  <ok.name-1>4</ok.name-1>',
        '  <é>5</é>',
        '  <😀>7</😀>',
        '</r>',
      }, '\n'),
      xml.format(doc, 'r')
    )
  end)

  it('escapes attribute values, including whitespace, and writes an empty string as a self closing element', function()
    eq(
      '<r>\n  <item key="&quot;&#10;&#09;&#13;&amp;">1</item>\n  <e />\n</r>',
      xml.format(vim.json.decode('{"\\"\\n\\t\\r&":1,"e":""}'), 'r')
    )
  end)
end)
