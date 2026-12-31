local opencode_go = require('agent.providers.opencode_go')
local opencode = require('agent.providers.opencode')

local catalog = {}

catalog.CHAT_COMPLETIONS = 'chat-completions'
catalog.DEFAULT_PROVIDER = 'openai'
catalog.DEFAULT_MODEL = 'opencode/deepseek-v4.1-flash'

catalog.PROVIDERS = {
  openai = {
    display_name = 'OpenAI',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.openai.com/v1',
    env = { 'OPENAI_API_KEY' },
  },
  google = {
    display_name = 'Google AI Studio',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://generativelanguage.googleapis.com/v1beta/openai',
    env = { 'GOOGLE_GENERATIVE_AI_API_KEY', 'GEMINI_API_KEY' },
  },
  gateway = {
    display_name = 'AI Gateway',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://ai-gateway.vercel.sh/v1',
    env = { 'AI_GATEWAY_API_KEY' },
  },
  opencode = opencode.SPEC,
  ['opencode-go'] = opencode_go.SPEC,
  openrouter = {
    display_name = 'OpenRouter',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://openrouter.ai/api/v1',
    env = { 'OPENROUTER_API_KEY' },
  },
  groq = {
    display_name = 'Groq',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.groq.com/openai/v1',
    env = { 'GROQ_API_KEY' },
  },
  deepseek = {
    display_name = 'DeepSeek',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.deepseek.com/v1',
    env = { 'DEEPSEEK_API_KEY' },
    protocol_options = { replay_reasoning = true },
  },
  mistral = {
    display_name = 'Mistral',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.mistral.ai/v1',
    env = { 'MISTRAL_API_KEY' },
  },
  xai = {
    display_name = 'xAI',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.x.ai/v1',
    env = { 'XAI_API_KEY' },
  },
  moonshot = {
    display_name = 'Moonshot AI',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.moonshot.ai/v1',
    env = { 'MOONSHOT_API_KEY' },
    protocol_options = { replay_reasoning = true },
  },
  zai = {
    display_name = 'Z.AI',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.z.ai/api/paas/v4',
    env = { 'ZAI_API_KEY' },
  },
  minimax = {
    display_name = 'MiniMax',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'https://api.minimax.io/v1',
    env = { 'MINIMAX_API_KEY' },
    protocol_options = { replay_reasoning = true },
  },
  dashscope = {
    display_name = 'Alibaba Cloud Model Studio',
    protocol = catalog.CHAT_COMPLETIONS,
    env = { 'DASHSCOPE_API_KEY' },
  },
  ['lm-studio'] = {
    display_name = 'LM Studio',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:1234/v1',
    base_url_env = 'LM_STUDIO_BASE_URL',
    keyless = true,
    supports_discovery = true,
    protocol_options = { include_usage = false },
  },
  ['llama-cpp'] = {
    display_name = 'llama.cpp',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:8080/v1',
    base_url_env = 'LLAMA_CPP_BASE_URL',
    keyless = true,
    supports_discovery = true,
    extra_body = { cache_prompt = true },
  },
  vllm = {
    display_name = 'vLLM',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:8000/v1',
    base_url_env = 'VLLM_BASE_URL',
    keyless = true,
    supports_discovery = true,
  },
  ollama = {
    display_name = 'Ollama',
    protocol = catalog.CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:11434/v1',
    base_url_env = 'OLLAMA_BASE_URL',
    env = {},
    keyless = true,
    supports_discovery = true,
  },
}

function catalog.get(id)
  return catalog.PROVIDERS[id]
end

function catalog.enumerate()
  local out = {}

  for id, spec in pairs(catalog.PROVIDERS) do
    out[#out + 1] = { id = id, display_name = spec.display_name }
  end

  table.sort(out, function(a, b)
    return a.id < b.id
  end)

  return out
end

return catalog
