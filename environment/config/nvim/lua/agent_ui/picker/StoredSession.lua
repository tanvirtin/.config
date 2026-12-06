local dataclass = require('core.dataclass')

local STRING = { type = 'string' }

return dataclass.define('StoredSession', {
  id = { type = 'string', required = true },
  agent = { type = 'string', required = true },
  title = STRING,
  updated_at = STRING,
})
