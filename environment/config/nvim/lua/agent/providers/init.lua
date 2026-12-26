local list = require('core.utils.list')
local object = require('core.utils.object')
local env = require('core.system.env')
local async = require('core.async')
local json = require('core.utils.json')
local errors = require('agent.errors')
local catalog = require('agent.providers.catalog')
local ChatModel = require('agent.models.ChatModel')
local Transport = require('agent.providers.Transport')
local RetryModel = require('agent.models.RetryModel')
local ChatCompletions = require('agent.protocols.ChatCompletions')
local default_env = require('agent.schema.env')

local providers = {}
local PROTOCOLS = {
  [catalog.CHAT_COMPLETIONS] = { model = ChatModel, codec = ChatCompletions, models_path = '/models' },
}

providers.CATALOG = catalog.PROVIDERS
providers.DEFAULT = catalog.DEFAULT_PROVIDER
providers.DEFAULT_MODEL = catalog.DEFAULT_MODEL

function providers.get(id)
  return catalog.get(id)
end

function providers.get_catalog()
  return catalog.enumerate()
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
  if type(name) ~= 'string' then return { model = name } end

  if providers.get(name) then return { provider = name } end

  local id, model = name:match('^([%w_%-]+)/(.+)$')

  if id and providers.get(id) then return { provider = id, model = model } end

  return { model = name }
end

function providers.parse_model_ref(provider, model)
  if not provider and type(model) == 'string' then
    local ref = providers.split(model)
    provider, model = ref.provider, ref.model
  end

  local auto = model == 'auto'
  if auto then model = nil end

  return { provider = provider, model = model, auto = auto }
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
  options = options or {}
  local overrides = options.env
  provider = provider or providers._read_env('DEFAULT_PROVIDER', overrides) or providers.DEFAULT

  local spec = providers.get(provider)

  if not spec then return nil, string.format('unknown provider: %s', tostring(provider)) end

  local resolved = object.deep_copy(spec)
  local api_key = options.api_key or env.global('agent_api_key') or providers.resolve_key(spec, overrides)
  local env_base_url = spec.base_url_env and providers._read_env(spec.base_url_env, overrides)
  local base_url = options.base_url or env.global('agent_url') or env_base_url or spec.base_url

  if not api_key and type(spec.resolve_key) == 'function' then api_key = spec.resolve_key(spec, base_url) end

  resolved.id = provider
  resolved.api_key = api_key
  resolved.base_url = base_url
  resolved.local_server = providers.is_local_url(base_url)
  resolved.supports_discovery = spec.supports_discovery == true or resolved.local_server
  resolved.protocol = options.protocol or spec.protocol or catalog.CHAT_COMPLETIONS
  if resolved.protocol == 'openai' then resolved.protocol = catalog.CHAT_COMPLETIONS end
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
  local ref = providers.parse_model_ref(
    options.provider or env.global('agent_provider'),
    options.model or env.global('agent_model')
  )

  return providers._resolve_endpoint(ref.provider, options)
end

function providers.resolve(options)
  options = options or {}
  local ref = providers.parse_model_ref(options.provider, options.model)

  local resolved, err = providers._resolve_endpoint(ref.provider, options)
  if not resolved then return nil, err end

  resolved.model = ref.model or providers._read_env('DEFAULT_MODEL', options.env)
  if not resolved.model or resolved.model == '' then
    return nil, string.format('%s needs a model: pass provider/model or set DEFAULT_MODEL', resolved.display_name)
  end

  return resolved
end

function providers._extract_ctx_from_args(args)
  if not list.is_list(args) then return nil end

  for index = 1, #args do
    local arg = args[index]
    if arg == '--ctx-size' or arg == '-c' then
      local next_val = tonumber(args[index + 1])
      if next_val and next_val > 0 then return next_val end
    elseif type(arg) == 'string' then
      local inline = arg:match('^%-%-ctx%-size=(%d+)$')
      local parsed = inline and tonumber(inline)
      if parsed and parsed > 0 then return parsed end
    end
  end
end

function providers._select_preferred_model(catalog_result)
  local priority = { loaded = 1, sleeping = 2, loading = 3 }
  local best_id, best_rank

  for _, entry in ipairs(catalog_result.models or {}) do
    local rank = priority[entry.status] or 4
    if not best_rank or rank < best_rank then
      best_id, best_rank = entry.id, rank
    end
  end

  return best_id or (catalog_result.ids and catalog_result.ids[1])
end

function providers.fetch_models(options)
  options = options or {}
  local endpoint, err = providers._resolve_endpoint(options.provider, options)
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
  local policy = options.retry and RetryModel.build_policy(options.retry)
  local result
  for index = 1, policy and policy.max_attempts or 1 do
    local ok, response = pcall(transport.stream, transport, request)
    if not ok then return nil, 'model discovery failed: ' .. tostring(response) end
    result = response
    if not policy or (result.status and result.status < 400 and (result.code or 0) == 0) then break end
    local failure = errors.build_provider_error({
      kind = (not result.status or (result.code or 0) ~= 0) and 'connection' or nil,
      status = result.status,
    }, endpoint.id)
    local delay = RetryModel.calculate_delay(policy, failure, index)
    if not delay then break end
    policy.scheduler:sleep(delay)
  end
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
      local status = type(model.status) == 'table' and type(model.status.value) == 'string' and model.status.value
        or nil
      local ctx = type(model.meta) == 'table' and tonumber(model.meta.n_ctx)
      ctx = (ctx and ctx > 0 and ctx)
        or (type(model.status) == 'table' and providers._extract_ctx_from_args(model.status.args))
        or tonumber(model.context_length)
        or tonumber(model.max_model_len)
      if (ctx and ctx > 0) or status then
        metadata[model.id] = {
          context_window = ctx and ctx > 0 and ctx or nil,
          status = status,
        }
      end
    end
  end
  local names = object.keys(ids)
  table.sort(names)
  return { names = names, metadata = metadata }
end

function providers.check_endpoint(options)
  options = options or {}
  local endpoint, err = providers._resolve_endpoint(options.provider, options)
  if not endpoint then return { reachable = false, error = err } end

  local resolved_catalog, fetch_err = providers.fetch_models({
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
  local models = resolved_catalog and resolved_catalog.names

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

function providers._find_local_models(options)
  local fetch_options = {
    retry = options.retry,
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
  local ok, result, err = task:pwait(5500)
  if not ok then
    if not task:completed() then task:close() end
    return nil, 'model discovery timed out'
  end

  return result, err
end

function providers.fetch_catalog(options)
  local resolved_catalog, err = providers._find_local_models(options or {})
  local names, metadata = resolved_catalog and resolved_catalog.names, resolved_catalog and resolved_catalog.metadata
  if not names then return nil, err end

  local models = {}
  for _, id in ipairs(names) do
    local meta = metadata and metadata[id] or nil
    models[#models + 1] = {
      id = id,
      context_window = meta and meta.context_window or nil,
      status = meta and meta.status or nil,
    }
  end

  return { ids = names, models = models, metadata = metadata or {} }
end

function providers.build_model(options)
  options = options or {}

  local ref = providers.parse_model_ref(
    options.provider or env.global('agent_provider'),
    options.model or env.global('agent_model')
  )
  local provider, model = ref.provider, ref.model
  local resolved_ref = providers.split(providers.DEFAULT_MODEL)
  local default_provider, default_model = resolved_ref.provider, resolved_ref.model
  local configured_provider = provider or providers._read_env('DEFAULT_PROVIDER', options.env)
  local discovered, discovered_meta

  if (not model and not providers._read_env('DEFAULT_MODEL', options.env)) or options.discover == true then
    if not model and not configured_provider then
      model = providers.DEFAULT_MODEL
    elseif not model and configured_provider == default_provider then
      model = default_model
    elseif configured_provider then
      local endpoint = providers._resolve_endpoint(configured_provider, options)
      if endpoint and endpoint.supports_discovery then
        local found, fetch_err = providers.fetch_catalog({
          provider = endpoint.id,
          api_key = endpoint.api_key,
          base_url = endpoint.base_url,
          protocol = endpoint.protocol,
          headers = options.headers,
          env = options.env,
          transport = options.transport,
          connect_timeout = options.connect_timeout,
          retry = endpoint.local_server and not model and options.retry,
        })
        if found and #found.ids > 0 then
          discovered = found.ids
          discovered_meta = found.metadata
          if not model then model = providers._select_preferred_model(found) end
        elseif not model then
          return nil,
            string.format(
              '%s has no loaded models (%s): start the server or pass provider/model',
              endpoint.display_name,
              tostring(fetch_err or 'empty /models response')
            )
        end
      end
    end
  end

  local resolved, err = providers.resolve({
    provider = provider,
    model = model,
    api_key = options.api_key,
    base_url = options.base_url,
    headers = options.headers,
    protocol = options.protocol,
    env = options.env,
  })

  if not resolved then return nil, err end

  local codec_options = resolved.model_protocol_options and resolved.model_protocol_options[resolved.model]
  local merged_protocol_options =
    object.extend({}, resolved.protocol_options or {}, codec_options or {}, options.protocol_options or {})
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
  if retry then return { model = RetryModel(target, retry == true and {} or retry), discovered = discovered } end
  return { model = target, discovered = discovered }
end

return providers
