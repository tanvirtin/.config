local lazy = require('core.lazy')

local object = require('core.utils.object')
local assertion = lazy('core.testing.assertion')

local is_registered = false

local state = {}

local env = {}

function env._reset()
  is_registered = false
  state = {}
end

function env.register_module()
  if is_registered then return end
  is_registered = true

  state = object.assign({}, vim.fn.environ())
  state['LC_ALL'] = 'C'
  state['LANGUAGE'] = 'C'
end

function env.set(key, value)
  assertion.assert_string(key).assert_types(value, { 'string', 'number', 'boolean' })
  state[key] = value
  return env
end

function env.get(key)
  assertion.assert_string(key)
  return state[key]
end

function env.global(name)
  return vim.g[name]
end

function env.server_address()
  return (vim.v.servername ~= '' and vim.v.servername) or vim.fn.serverstart()
end

function env.progpath()
  return vim.v.progpath
end

function env.var(name)
  return vim.env[name]
end

return env
