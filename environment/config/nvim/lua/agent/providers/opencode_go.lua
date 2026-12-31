local auth = require('agent.providers.opencode_auth')

local opencode_go = {}

function opencode_go.resolve_key(spec, base_url)
  return auth.resolve_key(spec, base_url, { 'opencode-go', 'opencode' }, 'opencode-api-key')
end

opencode_go.SPEC = {
  display_name = 'OpenCode Go',
  protocol = 'chat-completions',
  base_url = 'https://opencode.ai/inference/go/openai/v1',
  env = { 'OPENCODE_GO_API_KEY', 'OPENCODE_API_KEY' },
  resolve_key = opencode_go.resolve_key,
  extra_headers = auth.build_headers,
  supports_discovery = true,
  model_protocol_options = { ['deepseek-v4.1-flash'] = { replay_reasoning = true } },
}

return opencode_go
