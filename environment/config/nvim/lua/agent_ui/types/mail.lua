local str = require('core.utils.str')

local mail = {}

mail.PATTERN = '^<mail from="([^"]+)">\n(.-)\n</mail>$'

function mail.wrap(from, text)
  return string.format('<mail from="%s">\n%s\n</mail>', from, str.trim(text))
end

function mail.parse(text)
  if type(text) ~= 'string' then return nil end

  local from, body = str.trim(text):match(mail.PATTERN)

  if not from then return nil end

  return { from = from, body = body }
end

return mail
