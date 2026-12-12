local async = require('core.async')

local suspend = {}

local wait = async.wrap(function(register, done)
  return register(done)
end, 2)

function suspend.wait(register)
  return wait(register)
end

return suspend
