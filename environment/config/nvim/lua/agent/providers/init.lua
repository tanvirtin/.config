local list = require('core.utils.list')
local object = require('core.utils.object')
local fs = require('core.system.fs')
local env = require('core.system.env')
local async = require('core.async')
local Timer = require('core.Timer')
local json = require('core.utils.json')
local process = require('core.system.process')
local ChatModel = require('agent.models.ChatModel')
local Transport = require('agent.providers.Transport')
local RetryModel = require('agent.models.RetryModel')
local ChatCompletions = require('agent.protocols.ChatCompletions')
local default_env = require('agent.schema.env')

local providers = {}
local CHAT_COMPLETIONS = 'chat-completions'
local PROTOCOLS = {
  [CHAT_COMPLETIONS] = { model = ChatModel, codec = ChatCompletions, models_path = '/models' },
}
local process_session = string.format('tin-%d-%s', process.pid(), tostring(Timer.hrtime()))

function providers._build_opencode_headers(conversation_id)
  return {
    ['User-Agent'] = 'tin/1.0',
    ['x-opencode-session'] = process_session .. '/' .. conversation_id,
  }
end

providers.CATALOG = {
  openai = {
    display_name = 'OpenAI',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.openai.com/v1',
    env = { 'OPENAI_API_KEY' },
  },
  google = {
    display_name = 'Google AI Studio',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://generativelanguage.googleapis.com/v1beta/openai',
    env = { 'GOOGLE_GENERATIVE_AI_API_KEY', 'GEMINI_API_KEY' },
  },
  gateway = {
    display_name = 'AI Gateway',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://ai-gateway.vercel.sh/v1',
    env = { 'AI_GATEWAY_API_KEY' },
  },
  ['opencode-go'] = {
    display_name = 'OpenCode Go',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://opencode.ai/inference/go/openai/v1',
    env = { 'OPENCODE_GO_API_KEY', 'OPENCODE_API_KEY' },
    extra_headers = providers._build_opencode_headers,
    model_protocol_options = { ['deepseek-v4.1-flash'] = { replay_reasoning = true } },
  },
  openrouter = {
    display_name = 'OpenRouter',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://openrouter.ai/api/v1',
    env = { 'OPENROUTER_API_KEY' },
  },
  groq = {
    display_name = 'Groq',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.groq.com/openai/v1',
    env = { 'GROQ_API_KEY' },
  },
  deepseek = {
    display_name = 'DeepSeek',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.deepseek.com/v1',
    env = { 'DEEPSEEK_API_KEY' },
    protocol_options = { replay_reasoning = true },
  },
  mistral = {
    display_name = 'Mistral',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.mistral.ai/v1',
    env = { 'MISTRAL_API_KEY' },
  },
  xai = {
    display_name = 'xAI',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.x.ai/v1',
    env = { 'XAI_API_KEY' },
  },
  moonshot = {
    display_name = 'Moonshot AI',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.moonshot.ai/v1',
    env = { 'MOONSHOT_API_KEY' },
    protocol_options = { replay_reasoning = true },
  },
  zai = {
    display_name = 'Z.AI',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.z.ai/api/paas/v4',
    env = { 'ZAI_API_KEY' },
  },
  minimax = {
    display_name = 'MiniMax',
    protocol = CHAT_COMPLETIONS,
    base_url = 'https://api.minimax.io/v1',
    env = { 'MINIMAX_API_KEY' },
    protocol_options = { replay_reasoning = true },
  },
  dashscope = {
    display_name = 'Alibaba Cloud Model Studio',
    protocol = CHAT_COMPLETIONS,
    env = { 'DASHSCOPE_API_KEY' },
  },
  ['lm-studio'] = {
    display_name = 'LM Studio',
    protocol = CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:1234/v1',
    base_url_env = 'LM_STUDIO_BASE_URL',
    keyless = true,
    local_server = true,
    protocol_options = { include_usage = false },
  },
  ['llama-cpp'] = {
    display_name = 'llama.cpp',
    protocol = CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:8080/v1',
    base_url_env = 'LLAMA_CPP_BASE_URL',
    keyless = true,
    local_server = true,
    extra_body = { cache_prompt = true },
    protocol_options = { include_usage = false },
  },
  vllm = {
    display_name = 'vLLM',
    protocol = CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:8000/v1',
    base_url_env = 'VLLM_BASE_URL',
    keyless = true,
    local_server = true,
  },
  ollama = {
    display_name = 'Ollama',
    protocol = CHAT_COMPLETIONS,
    base_url = 'http://127.0.0.1:11434/v1',
    base_url_env = 'OLLAMA_BASE_URL',
    env = {},
    keyless = true,
    local_server = true,
  },
}

providers.DEFAULT = 'openai'

function providers.get(id)
  local spec = providers.CATALOG[id]

  if not spec then return nil end

  return spec
end

function providers.get_catalog()
  local out = {}

  for id, spec in pairs(providers.CATALOG) do
    out[#out + 1] = { id = id, display_name = spec.display_name }
  end

  table.sort(out, function(a, b)
    return a.id < b.id
  end)

  return out
end

function providers._read_env(name, overrides)
  if type(overrides) == 'table' then
    local value = overrides[name]
    if value ~= nil and value ~= '' then return value end
  end

  local value = env.var(name)
  if value ~= nil and value ~= '' then return value end
end

function providers.resolve_key(spec, overrides)
  if spec.api_key ~= nil and spec.api_key ~= '' then return spec.api_key end

  for _, name in ipairs(spec.env or {}) do
    local value = providers._read_env(name, overrides)

    if value ~= nil then return value end
  end
end

function providers.split(name)
  if type(name) ~= 'string' then return nil, name end

  if providers.get(name) then return name, nil end

  local id, model = name:match('^([%w_%-]+)/(.+)$')

  if id and providers.get(id) then return id, model end

  return nil, name
end

function providers._read_opencode_key()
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

function providers.is_local_url(url)
  if type(url) ~= 'string' then return false end

  local authority = url:match('^https?://([^/?#]+)')
  if not authority then return false end

  authority = authority:gsub('^.*@', '')
  local host = authority:match('^(%[[^%]]+%])') or authority:match('^([^:]+)')
  if not host then return false end

  host = host:lower()
  return host == '127.0.0.1' or host == 'localhost' or host == '[::1]' or host == '0.0.0.0'
end

function providers._resolve_endpoint(provider, options)
  local overrides = options.env
  provider = provider or providers._read_env('DEFAULT_PROVIDER', overrides) or providers.DEFAULT

  local spec = providers.get(provider)

  if not spec then return nil, string.format('unknown provider: %s', tostring(provider)) end

  local resolved = object.deep_copy(spec)
  local api_key = options.api_key or providers.resolve_key(spec, overrides)
  local env_base_url = spec.base_url_env and providers._read_env(spec.base_url_env, overrides)
  local base_url = options.base_url or env_base_url or spec.base_url

  if not api_key and provider == 'opencode-go' and base_url == spec.base_url then
    api_key = providers._read_opencode_key()
  end

  resolved.id = provider
  resolved.api_key = api_key
  resolved.base_url = base_url
  resolved.local_server = providers.is_local_url(base_url)
  resolved.protocol = options.protocol or spec.protocol or CHAT_COMPLETIONS
  if resolved.protocol == 'openai' then resolved.protocol = CHAT_COMPLETIONS end
  if not PROTOCOLS[resolved.protocol] then return nil, 'unknown protocol: ' .. tostring(resolved.protocol) end
  resolved.headers = options.headers or {}

  if not base_url or base_url == '' then return nil, spec.display_name .. ' needs a base URL' end

  if not resolved.api_key and not spec.keyless then
    return nil, string.format('%s needs %s', spec.display_name, table.concat(spec.env, ' or '))
  end

  return resolved
end

function providers.resolve_endpoint(options)
  options = options or {}
  local provider = options.provider or env.global('agent_provider')
  local model = options.model or env.global('agent_model')
  if not provider and type(model) == 'string' then provider = providers.split(model) end

  return providers._resolve_endpoint(provider, {
    api_key = options.api_key or env.global('agent_api_key'),
    base_url = options.base_url or env.global('agent_url'),
    protocol = options.protocol,
    env = options.env,
  })
end

function providers.resolve(options)
  options = options or {}
  local provider, model = options.provider, options.model
  if not provider then
    provider, model = providers.split(model)
  end

  local resolved, err = providers._resolve_endpoint(provider, options)
  if not resolved then return nil, err end

  resolved.model = model or providers._read_env('DEFAULT_MODEL', options.env)
  if not resolved.model or resolved.model == '' then
    return nil, string.format('%s needs a model: pass provider/model or set DEFAULT_MODEL', resolved.display_name)
  end

  return resolved
end

function providers.fetch_models(options)
  options = options or {}
  local endpoint, err = providers._resolve_endpoint(options.provider, {
    api_key = options.api_key or env.global('agent_api_key'),
    base_url = options.base_url or env.global('agent_url'),
    protocol = options.protocol,
    env = options.env,
  })
  if not endpoint then return nil, err end

  local headers = { Accept = 'application/json' }
  if endpoint.api_key then headers.Authorization = 'Bearer ' .. endpoint.api_key end
  for name, value in pairs(options.headers or {}) do
    headers[name] = value
  end
  local request = {
    url = endpoint.base_url:gsub('/+$', '') .. PROTOCOLS[endpoint.protocol].models_path,
    headers = headers,
  }
  if options.connect_timeout ~= nil then request.connect_timeout = options.connect_timeout end
  if options.max_time ~= nil then request.max_time = options.max_time end

  local transport = options.transport or Transport()
  local stream_ok, result = pcall(transport.stream, transport, request)
  if not stream_ok then return nil, 'model discovery failed: ' .. tostring(result) end
  if (result.code and result.code ~= 0) or not result.status then return nil, 'model discovery connection failed' end
  if result.status >= 400 then return nil, 'model discovery failed (HTTP ' .. result.status .. ')' end

  local ok, decoded = pcall(json.decode, result.body)
  if not ok or type(decoded) ~= 'table' or not list.is_list(decoded.data) then
    return nil, 'invalid model discovery response'
  end

  local ids, metadata = {}, {}
  for _, model in ipairs(decoded.data) do
    if type(model) == 'table' and type(model.id) == 'string' and model.id ~= '' then
      ids[model.id] = true
      local ctx = (type(model.meta) == 'table' and tonumber(model.meta.n_ctx))
        or tonumber(model.context_length)
        or tonumber(model.max_model_len)
      if ctx and ctx > 0 then metadata[model.id] = { context_window = ctx } end
    end
  end
  local names = object.keys(ids)
  table.sort(names)
  return names, nil, metadata
end

function providers.check_endpoint(options)
  options = options or {}
  local endpoint, err = providers._resolve_endpoint(options.provider, {
    api_key = options.api_key or env.global('agent_api_key'),
    base_url = options.base_url or env.global('agent_url'),
    protocol = options.protocol,
    env = options.env,
  })
  if not endpoint then return { reachable = false, error = err } end

  local models, fetch_err = providers.fetch_models({
    provider = endpoint.id,
    api_key = endpoint.api_key,
    base_url = endpoint.base_url,
    protocol = endpoint.protocol,
    headers = options.headers,
    transport = options.transport,
    env = options.env,
    connect_timeout = options.connect_timeout or 2,
    max_time = options.max_time or 5,
  })

  if not models then
    return {
      reachable = false,
      provider = endpoint.id,
      base_url = endpoint.base_url,
      is_local = endpoint.local_server == true,
      error = fetch_err,
    }
  end

  return {
    reachable = true,
    provider = endpoint.id,
    base_url = endpoint.base_url,
    is_local = endpoint.local_server == true,
    models = models,
  }
end

providers.DEFAULT_MODEL = 'opencode-go/deepseek-v4.1-flash'

function providers._find_local_models(options)
  local fetch_options = {
    provider = options.provider,
    api_key = options.api_key,
    base_url = options.base_url,
    protocol = options.protocol,
    headers = options.headers,
    env = options.env,
    transport = options.transport,
    connect_timeout = options.connect_timeout or 2,
    max_time = options.max_time or 5,
  }
  if async.is_in_task() then return providers.fetch_models(fetch_options) end

  local task = async.task(function()
    return providers.fetch_models(fetch_options)
  end)
  local ok, models, err, metadata = task:pwait(5500)
  if not ok then
    if not task:completed() then task:close() end
    return nil, 'model discovery timed out'
  end

  return models, err, metadata
end

function providers.build_model(options)
  options = options or {}

  local provider = options.provider or env.global('agent_provider')
  local model = options.model or env.global('agent_model')
  if not provider and type(model) == 'string' then
    provider, model = providers.split(model)
  end
  local default_provider, default_model = providers.split(providers.DEFAULT_MODEL)
  local configured_provider = provider or providers._read_env('DEFAULT_PROVIDER', options.env)
  local discovered, discovered_meta

  if model == 'auto' then model = nil end

  if not model and not providers._read_env('DEFAULT_MODEL', options.env) then
    if not configured_provider then
      model = providers.DEFAULT_MODEL
    elseif configured_provider == default_provider then
      model = default_model
    else
      local endpoint = providers._resolve_endpoint(configured_provider, {
        api_key = options.api_key or env.global('agent_api_key'),
        base_url = options.base_url or env.global('agent_url'),
        protocol = options.protocol,
        env = options.env,
      })
      if endpoint and endpoint.local_server then
        local models, fetch_err, metadata = providers._find_local_models({
          provider = endpoint.id,
          api_key = endpoint.api_key,
          base_url = endpoint.base_url,
          protocol = endpoint.protocol,
          headers = options.headers,
          env = options.env,
          transport = options.transport,
          connect_timeout = options.connect_timeout,
        })
        if not models or #models == 0 then
          return nil,
            string.format(
              '%s has no loaded models (%s): start the server or pass provider/model',
              endpoint.display_name,
              tostring(fetch_err or 'empty /models response')
            )
        end
        discovered = models
        discovered_meta = metadata
        model = models[1]
      end
    end
  end

  local resolved, err = providers.resolve({
    provider = provider,
    model = model,
    api_key = options.api_key or env.global('agent_api_key'),
    base_url = options.base_url or env.global('agent_url'),
    headers = options.headers,
    protocol = options.protocol,
    env = options.env,
  })

  if not resolved then return nil, err end

  local codec_options = resolved.model_protocol_options and resolved.model_protocol_options[resolved.model]
  local merged_protocol_options =
    object.extend({}, codec_options or resolved.protocol_options or {}, options.protocol_options or {})
  local protocol = PROTOCOLS[resolved.protocol]
  local extra_body
  if resolved.extra_body or options.extra_body then
    extra_body = object.extend({}, resolved.extra_body or {}, options.extra_body or {})
  end
  local model_meta = discovered_meta and discovered_meta[resolved.model] or nil
  local target = protocol.model({
    model_route = resolved.id .. '/' .. resolved.model,
    provider_name = resolved.id,
    model_name = resolved.model,
    base_url = resolved.base_url,
    api_key = resolved.api_key,
    headers = resolved.headers,
    extra_headers = resolved.extra_headers,
    extra_body = extra_body,
    connect_timeout = options.connect_timeout,
    context_window = model_meta and model_meta.context_window or nil,
    is_local = resolved.local_server == true,
    protocol = protocol.codec(merged_protocol_options),
    transport = options.transport,
    env = default_env,
  })
  local retry = options.retry
  if retry == nil then retry = env.global('agent_retry') end
  if retry then return RetryModel(target, retry == true and {} or retry), nil, discovered end
  return target, nil, discovered
end

return providers
