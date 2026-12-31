local auth = require('agent.providers.opencode_auth')

local opencode = {}

function opencode.resolve_key(spec, base_url)
  return auth.resolve_key(spec, base_url, { 'opencode', 'opencode-go' }, 'opencode-api-key')
end

opencode.SPEC = {
  display_name = 'OpenCode Console',
  protocol = 'chat-completions',
  base_url = 'https://opencode.ai/inference/openai/v1',
  env = { 'OPENCODE_API_KEY', 'OPENCODE_GO_API_KEY' },
  resolve_key = opencode.resolve_key,
  extra_headers = auth.build_headers,
  supports_discovery = true,
  model_protocol_options = { ['deepseek-v4.1-flash'] = { replay_reasoning = true } },
}

return opencode
