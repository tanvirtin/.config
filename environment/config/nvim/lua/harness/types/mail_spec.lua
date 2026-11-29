local mail = require('harness.types.mail')

local eq = assert.are.same

describe('harness.types.mail:', function()
  it('wraps a message with its sender, and reads it back', function()
    local wrapped = mail.wrap('h5', '  split the work:\nyou take the picker  ')

    eq('<mail from="h5">\nsplit the work:\nyou take the picker\n</mail>', wrapped)
    eq({ 'h5', 'split the work:\nyou take the picker' }, { mail.parse(wrapped) })
    eq({ 'h5', 'hi' }, { mail.parse('\n' .. mail.wrap('h5', 'hi') .. '\n') })
  end)

  it('reads a plain prompt as no mail', function()
    eq(nil, mail.parse('fix the picker'))
    eq(nil, mail.parse('<mail from="h5">unclosed'))
    eq(nil, mail.parse(nil))
  end)
end)
