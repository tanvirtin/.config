local errors = {}

function errors.new(kind, message, extra)
  local err = { kind = kind, message = message, agent_error = true }

  for key, value in pairs(extra or {}) do
    err[key] = value
  end

  return err
end

function errors.raise(kind, message, extra)
  error(errors.new(kind, message, extra), 0)
end

function errors.is(value)
  return type(value) == 'table' and value.agent_error == true
end

function errors.wrap(value)
  if errors.is(value) then return value end

  return errors.new('ToolRaised', tostring(value))
end

function errors.is_provider(value)
  return errors.is(value) and value.provider == true
end

function errors.is_transient(value)
  if not errors.is_provider(value) or value.partial_response then return false end
  if value.kind == 'ProviderConnectionFailed' or value.kind == 'ProviderRateLimited' then return true end

  local status = value.status
  return status == 408 or (type(status) == 'number' and status >= 500 and status <= 599)
end

function errors.describe(err)
  return err.kind .. ': ' .. (err.detail or err.message)
end

function errors.build_provider_error(spec, model_name)
  local kind = spec.kind

  if kind == 'rate_limit' then
    return errors.new('ProviderRateLimited', spec.message or 'rate limited', { provider = true, status = 429 })
  end

  if kind == 'connection' then
    return errors.new('ProviderConnectionFailed', spec.message or 'connection lost', { provider = true })
  end

  local head = string.format('status_code: %s, model_name: %s', tostring(spec.status), model_name)

  return errors.new('ProviderRequestFailed', head, {
    provider = true,
    status = spec.status,
    response_body = type(spec.body) == 'string' and spec.body or nil,
    detail = head .. ', body: ' .. (spec.body == nil and 'None' or tostring(spec.body)),
  })
end

return errors
