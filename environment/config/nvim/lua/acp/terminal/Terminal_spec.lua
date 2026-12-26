local vt = require('core.system.vt')
local Terminal = require('acp.terminal.Terminal')

local eq = assert.are.same

local native = vt.available() and it or pending

describe('acp.terminal.Terminal:', function()
  it('keeps the bytes a snapshot leaves and the chunks after it', function()
    local terminal = Terminal('t1'):apply({ output = 'a' }):apply({ chunk = 'b' }):apply({ chunk = 'c' })

    eq('abc', terminal:output())
    terminal:apply({ output = 'z' })
    eq('z', terminal:output())
    terminal:apply({ output = false })
    eq('', terminal:output())
  end)

  it('runs until an exit arrives', function()
    local terminal = Terminal('t1')

    eq(true, terminal:running())
    terminal:apply({ exit = { code = 0 } })
    eq(false, terminal:running())
  end)

  native('writes a chunk into a screen it already drew', function()
    local terminal = Terminal('t1'):apply({ chunk = 'x 10%' })

    eq({ 'x 10%' }, (terminal:render() or {}).lines)
    terminal:apply({ chunk = '\rx 99%' })
    eq({ 'x 99%' }, (terminal:render() or {}).lines)
  end)

  native('draws again from the bytes after it exits', function()
    local terminal = Terminal('t1'):apply({ chunk = 'a\n' }):apply({ exit = { code = 0 } })

    eq({ 'a' }, (terminal:render() or {}).lines)
    eq({ 'a' }, (terminal:render() or {}).lines)
    eq(nil, terminal.screen)
  end)

  it('renders nothing without libghostty-vt', function()
    vt._reset(false)

    local lines = (Terminal('t1'):apply({ chunk = 'a' }):render() or {}).lines

    vt._reset()
    eq(nil, lines)
  end)
end)
