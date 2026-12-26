local mail = require('agent_ui.types.mail')

local eq = assert.are.same

describe('agent_ui.types.mail:', function()
  it('wraps a message with its sender, and reads it back', function()
    local wrapped = mail.wrap('h5', '  split the work:\nyou take the picker  ')

    eq('<mail from="h5">\nsplit the work:\nyou take the picker\n</mail>', wrapped)
    eq({ from = 'h5', body = 'split the work:\nyou take the picker' }, mail.parse(wrapped))
    eq({ from = 'h5', body = 'hi' }, mail.parse('\n' .. mail.wrap('h5', 'hi') .. '\n'))
  end)

  it('reads a plain prompt as no mail', function()
    eq(nil, (mail.parse('fix the picker') or {}).from)
    eq(nil, (mail.parse('<mail from="h5">unclosed') or {}).from)
    eq(nil, (mail.parse(nil) or {}).from)
  end)
end)
