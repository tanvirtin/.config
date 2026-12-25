local fs = require('core.system.fs')
local env = require('core.system.env')
local Timer = require('core.Timer')
local json = require('core.utils.json')
local process = require('core.system.process')

local opencode_go = {}

local process_session = string.format('tin-%d-%s', process.pid(), tostring(Timer.hrtime()))

function opencode_go.build_headers(conversation_id)
  return {
    ['User-Agent'] = 'tin/1.0',
    ['x-opencode-session'] = process_session .. '/' .. conversation_id,
  }
end

function opencode_go.resolve_key(spec, base_url)
  if base_url ~= spec.base_url then return nil end

  local data_home = env.var('XDG_DATA_HOME') or fs.expand('~/.local/share')
  local file = io.open(fs.joinpath(data_home, 'opencode', 'auth.json'), 'r')

  if not file then return nil end

  local raw = file:read('*a')
  file:close()

  local ok, auth = pcall(json.decode, raw)

  if not ok or type(auth) ~= 'table' then return nil end

  for _, id in ipairs({ 'opencode-go', 'opencode' }) do
    local credential = auth[id]

    if type(credential) == 'table' and type(credential.key) == 'string' and credential.key ~= '' then
      return credential.key
    end
  end
end

opencode_go.SPEC = {
  display_name = 'OpenCode Go',
  protocol = 'chat-completions',
  base_url = 'https://opencode.ai/inference/go/openai/v1',
  env = { 'OPENCODE_GO_API_KEY', 'OPENCODE_API_KEY' },
  resolve_key = opencode_go.resolve_key,
  extra_headers = opencode_go.build_headers,
  model_protocol_options = { ['deepseek-v4.1-flash'] = { replay_reasoning = true } },
}

return opencode_go
