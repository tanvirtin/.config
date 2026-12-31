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
  local credentials = options.credentials ~= false
  local api_key = options.api_key
  if api_key == nil and credentials then
    api_key = env.global('agent_api_key') or providers.resolve_key(spec, overrides)
  end
  local env_base_url = spec.base_url_env and providers._read_env(spec.base_url_env, overrides)
  local global_url = options.global_url ~= false and env.global('agent_url') or nil
  local base_url = options.base_url or global_url or env_base_url or spec.base_url

  if credentials and not api_key and type(spec.resolve_key) == 'function' then
    api_key = spec.resolve_key(spec, base_url)
  end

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

  if not resolved.api_key and not spec.keyless and credentials then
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

  return providers._resolve_endpoint(ref.provider, object.extend({}, options, { credentials = false }))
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

function providers._fetch_models(options, policy)
  local endpoint, err =
    providers._resolve_endpoint(options.provider, object.extend({}, options, { credentials = false }))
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
        or (type(model.limit) == 'table' and tonumber(model.limit.context))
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

function providers.fetch_models(options)
  options = options or {}
  local policy = options.retry and RetryModel.build_policy(options.retry)
  if async.is_in_task() then return providers._fetch_models(options, policy) end

  local timeout = options.max_time or 5
  if policy then timeout = timeout * policy.max_attempts + policy.max_delay * (policy.max_attempts - 1) end
  local task = async.task(function()
    return providers._fetch_models(options, policy)
  end)
  local ok, result, err = task:pwait(math.ceil(timeout * 1000) + 500)
  if ok then return result, err end
  if task:completed() then return nil, 'model discovery failed: ' .. tostring(result) end
  task:close()
  return nil, 'model discovery timed out'
end

function providers.check_endpoint(options)
  options = options or {}
  local endpoint, err =
    providers._resolve_endpoint(options.provider, object.extend({}, options, { credentials = false }))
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

function providers.fetch_catalog(options)
  options = options or {}
  local catalog_result, err = providers.fetch_models(object.extend({}, options, {
    connect_timeout = options.connect_timeout or 2,
    max_time = options.max_time or 5,
  }))
  if not catalog_result then return nil, err end
  local names, metadata = catalog_result.names, catalog_result.metadata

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

function providers._has_model(catalog_result, model)
  for _, entry in ipairs(catalog_result.models or {}) do
    if entry.id == model then return true end
  end
  return false
end

function providers._model_route(provider_id, name)
  return provider_id .. '/' .. name
end

function providers._build_discovery_options(provider_id, base_provider, options)
  return {
    provider = provider_id,
    base_url = provider_id == base_provider and options.base_url or nil,
    protocol = provider_id == base_provider and options.protocol or nil,
    headers = provider_id == base_provider and options.headers or nil,
    env = options.env,
    transport = options.transport,
    connect_timeout = options.connect_timeout,
    global_url = provider_id == base_provider,
  }
end

function providers._discover_catalog(provider_ids, options, base_provider, retry, skip_retry)
  local catalog_result = { routes = {}, metadata = {}, by_provider = {}, errors = {}, order = {} }
  local seen = {}

  for _, provider_id in ipairs(provider_ids) do
    if not seen[provider_id] then
      seen[provider_id] = true
      local endpoint, endpoint_err = providers._resolve_endpoint(
        provider_id,
        object.extend(providers._build_discovery_options(provider_id, base_provider, options), { credentials = false })
      )

      if not endpoint then
        catalog_result.errors[provider_id] = endpoint_err
      elseif endpoint.supports_discovery then
        local found, err = providers.fetch_catalog({
          provider = endpoint.id,
          base_url = endpoint.base_url,
          protocol = endpoint.protocol,
          headers = provider_id == base_provider and options.headers or nil,
          env = options.env,
          transport = options.transport,
          connect_timeout = options.connect_timeout,
          max_time = options.max_time,
          retry = endpoint.local_server and not skip_retry and retry or nil,
        })

        if found then
          catalog_result.by_provider[provider_id] = found
          catalog_result.order[#catalog_result.order + 1] = provider_id
          for _, id in ipairs(found.ids or {}) do
            local route = providers._model_route(provider_id, id)

            catalog_result.routes[#catalog_result.routes + 1] = route
            local metadata = found.metadata and found.metadata[id]
            if metadata then catalog_result.metadata[route] = metadata end
          end
        else
          catalog_result.errors[provider_id] = err
        end
      end
    end
  end

  return catalog_result
end

function providers._select_model(options, retry)
  local ref = providers.parse_model_ref(
    options.provider or env.global('agent_provider'),
    options.model or env.global('agent_model')
  )
  if options.discover ~= true and (ref.model or providers._read_env('DEFAULT_MODEL', options.env)) then return ref end

  local provider = ref.provider or providers._read_env('DEFAULT_PROVIDER', options.env)
  local default = providers.split(providers.DEFAULT_MODEL)
  local default_model
  if not ref.model and (not provider or provider == default.provider) then
    if options.discover ~= true or not provider then
      ref.model = provider and default.model or providers.DEFAULT_MODEL
      return ref
    end
    default_model = default.model
  end
  if not provider then return ref end

  local provider_ids, seen = {}, {}
  local function add_provider(id)
    if type(id) == 'string' and not seen[id] then
      seen[id] = true
      provider_ids[#provider_ids + 1] = id
    end
  end
  if type(options.discover_providers) == 'table' and #options.discover_providers > 0 then
    for _, id in ipairs(options.discover_providers) do
      add_provider(id)
    end
  else
    add_provider(provider)
  end
  add_provider(provider)

  local catalog_result = providers._discover_catalog(provider_ids, options, provider, retry, ref.model ~= nil)
  local selected_provider, selected_model = provider, ref.model
  if not selected_model then
    local base_found = catalog_result.by_provider[provider]
    if base_found and #base_found.ids > 0 then
      selected_model = default_model and providers._has_model(base_found, default_model) and default_model
        or providers._select_preferred_model(base_found)
    else
      for _, provider_id in ipairs(provider_ids) do
        local found = catalog_result.by_provider[provider_id]
        if found and #found.ids > 0 then
          selected_provider = provider_id
          selected_model = providers._select_preferred_model(found)
          break
        end
      end
    end
    if not selected_model then
      local spec = providers.get(provider)
      local display = spec and spec.display_name or tostring(provider)
      return nil,
        string.format(
          '%s has no loaded models (%s): start the server or pass provider/model',
          display,
          tostring(catalog_result.errors[provider] or 'empty /models response')
        )
    end
  end

  return {
    provider = selected_provider,
    model = selected_model,
    auto = ref.auto,
    catalog = catalog_result,
  }
end

function providers._create_model(resolved, options, model_meta)
  local codec_options = resolved.model_protocol_options and resolved.model_protocol_options[resolved.model]
  local merged_protocol_options =
    object.extend({}, resolved.protocol_options or {}, codec_options or {}, options.protocol_options or {})
  local protocol = PROTOCOLS[resolved.protocol]
  local extra_body
  if resolved.extra_body or options.extra_body then
    extra_body = object.extend({}, resolved.extra_body or {}, options.extra_body or {})
  end
  return protocol.model({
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
end

function providers.build_model(options)
  options = options or {}
  local retry = options.retry
  if retry == nil then retry = env.global('agent_retry') end
  local selection, err = providers._select_model(options, retry)
  if not selection then return nil, err end

  local resolved_options = options
  if options.provider and selection.provider ~= options.provider then
    resolved_options = object.extend({}, options, { base_url = nil, extra_body = nil })
  end
  local resolved, resolve_err = providers.resolve({
    provider = selection.provider,
    model = selection.model,
    api_key = resolved_options.api_key,
    base_url = resolved_options.base_url,
    headers = resolved_options.headers,
    protocol = resolved_options.protocol,
    env = resolved_options.env,
  })
  if not resolved then return nil, resolve_err end

  local found = selection.catalog
  local route = providers._model_route(resolved.id, resolved.model)
  local metadata = found and found.metadata and found.metadata[route] or nil
  local model = providers._create_model(resolved, resolved_options, metadata)
  if retry then model = RetryModel(model, retry) end
  local discovered = found and #found.routes > 0 and found.routes or nil
  return { model = model, discovered = discovered, qualified = discovered ~= nil }
end

return providers
