local errors = require('agent.errors')
local list = require('core.utils.list')
local types = require('agent.schema.types')
local Model = require('agent.models.Model')
local attempt = require('agent.messages.attempt')

---@class agent.models.FallbackModel : agent.models.Model
---@field models agent.models.Model[]
---@field env table
local FallbackModel = Model:extend()

function FallbackModel:constructor(models, env)
  local primary = models[1]

  return { model_route = primary.model_route or primary.name, models = models, env = env }
end

function FallbackModel:begin()
  for _, model in ipairs(self.models) do
    model:begin()
  end
end

function FallbackModel:_build_failed_attempt(model, err)
  return attempt.ModelRequestAttempt({
    model_name = model:get_model_name(),
    provider_name = model:get_provider_name(),
    outcome = 'error',
    error = errors.describe(err),
    timestamp = types.now(self.env),
    kind = 'fallback',
  }, self.env)
end

function FallbackModel:request(history, settings, options)
  local failures = {}

  for _, model in ipairs(self.models) do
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
    failures[#failures + 1] = self:_build_failed_attempt(model, response)
  end

  errors.raise('AllModelsFailed', string.format('all models failed (%d)', #self.models), { failed_attempts = failures })
end

return FallbackModel
