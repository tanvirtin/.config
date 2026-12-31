local fs = require('core.system.fs')
local env = require('core.system.env')
local Timer = require('core.Timer')
local json = require('core.utils.json')
local process = require('core.system.process')

local opencode_auth = {}

local process_session = string.format('tin-%d-%s', process.pid(), tostring(Timer.hrtime()))

function opencode_auth.build_headers(conversation_id)
  return {
    ['User-Agent'] = 'tin/1.0',
    ['x-opencode-session'] = process_session .. '/' .. conversation_id,
  }
end

function opencode_auth.resolve_key(spec, base_url, auth_ids, service)
  if base_url ~= spec.base_url then return nil end

  local key = opencode_auth.resolve_auth_json(auth_ids)

  if key then return key end

  return opencode_auth.resolve_keychain(service or 'opencode-api-key')
end

function opencode_auth.resolve_auth_json(auth_ids)
  local data_home = env.var('XDG_DATA_HOME') or fs.expand('~/.local/share')
  local file = io.open(fs.joinpath(data_home, 'opencode', 'auth.json'), 'r')

  if not file then return nil end

  local raw = file:read('*a')
  file:close()

  local ok, auth = pcall(json.decode, raw)

  if not ok or type(auth) ~= 'table' then return nil end

  for _, id in ipairs(auth_ids or {}) do
    local credential = auth[id]

    if type(credential) == 'table' and type(credential.key) == 'string' and credential.key ~= '' then
      return credential.key
    end
  end
end

function opencode_auth.resolve_keychain(service)
  local result = vim.fn.system({ 'security', 'find-generic-password', '-s', service, '-w' })
  local key = result:gsub('%s+$', '')

  if vim.v.shell_error ~= 0 or key == '' then return nil end

  return key
end

return opencode_auth
