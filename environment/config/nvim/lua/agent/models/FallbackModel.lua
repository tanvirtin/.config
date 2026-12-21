local errors = require('agent.errors')
local list = require('core.utils.list')
local types = require('agent.schema.types')
local Model = require('agent.models.Model')
local attempt = require('agent.messages.attempt')
local default_env = require('agent.schema.env')

---@class agent.models.FallbackModel : agent.models.Model
---@field models agent.models.Model[]
---@field env table
local FallbackModel = Model:extend()

function FallbackModel:constructor(models, env)
  assert(type(models) == 'table' and #models > 0, 'FallbackModel requires at least one model')
  local primary = models[1]

  return { model_route = primary.model_route or primary.name, models = models, env = env or default_env }
end

function FallbackModel:get_model_name()
  local primary = self.models[1]

  return primary.get_model_name and primary:get_model_name() or primary.name
end

function FallbackModel:get_provider_name()
  local primary = self.models[1]

  return primary.get_provider_name and primary:get_provider_name() or nil
end

function FallbackModel:begin()
  for _, model in ipairs(self.models) do
    model:begin()
  end
end

function FallbackModel:_build_failed_attempt(model, err, started)
  local finished = types.now(self.env)

  return attempt.ModelRequestAttempt({
    model_name = model:get_model_name(),
    provider_name = model:get_provider_name(),
    outcome = 'error',
    error = errors.describe(err),
    timestamp = finished,
    duration = math.max(0, (finished.seconds - started.seconds) + (finished.micro - started.micro) / 1000000),
    kind = 'fallback',
  }, self.env)
end

function FallbackModel:request(history, settings, options)
  local failures = {}

  for _, model in ipairs(self.models) do
    local started = types.now(self.env)
    local ok, response = pcall(model.request, model, history, settings, options)

    if ok then
      if #failures > 0 then response.failed_attempts = list.extend(failures, response.failed_attempts or {}) end

      return response
    end

    if
      not errors.is_provider(response)
      or response.partial_response
      or (options and options.stream and #options.stream.response.blocks > 0)
    then
      error(response, 0)
    end

    list.extend(failures, response.failed_attempts or {})
    failures[#failures + 1] = self:_build_failed_attempt(model, response, started)
  end

  errors.raise('AllModelsFailed', string.format('all models failed (%d)', #self.models), { failed_attempts = failures })
end

return FallbackModel
