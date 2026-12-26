local list = require('core.utils.list')
local Object = require('core.Object')
local Model = require('agent.models.Model')
local errors = require('agent.errors')
local types = require('agent.schema.types')
local object = require('core.utils.object')
local attempt = require('agent.messages.attempt')
local deadline = require('agent.run.deadline')
local Scheduler = require('agent.Scheduler')
local default_env = require('agent.schema.env')

---@class agent.models.RetryModel : core.Object
---@field model agent.models.Model
---@field max_attempts integer
---@field initial_delay number
---@field max_delay number
---@field scheduler agent.Scheduler
---@field env? table
local RetryModel = Object:extend()

function RetryModel.build_policy(options)
  if not options or options == true then options = {} end
  local max_attempts = options.max_attempts or 3
  local initial_delay = options.initial_delay or 1
  local max_delay = options.max_delay or 30
  assert(max_attempts >= 1 and max_attempts % 1 == 0, 'max_attempts must be a positive integer')
  assert(initial_delay >= 0 and max_delay >= 0, 'retry delays must be nonnegative')

  return {
    max_attempts = max_attempts,
    initial_delay = initial_delay,
    max_delay = max_delay,
    scheduler = options.scheduler or Scheduler(),
    env = options.env or default_env,
  }
end

function RetryModel:constructor(model, options)
  local policy = RetryModel.build_policy(options)
  policy.model_route = Model.get_route(model)
  policy.model = model
  return policy
end

function RetryModel:get_model_route()
  return Model.get_route(self.model)
end

function RetryModel:get_model_name()
  return Model.get_name(self.model)
end

function RetryModel:get_provider_name()
  return Model.get_provider(self.model)
end

function RetryModel:is_local()
  return Model.is_local_model(self.model)
end

function RetryModel:get_context_window()
  return Model.get_context_window_of(self.model)
end

function RetryModel:get_endpoint_key()
  return Model.get_endpoint_key_of(self.model)
end

function RetryModel:begin()
  self.model:begin()
end

function RetryModel.calculate_delay(policy, failure, index)
  if index >= policy.max_attempts or not errors.is_transient(failure) or failure.should_retry == false then
    return nil
  end
  if failure.retry_after then
    if failure.retry_after > policy.max_delay then return nil end
    return failure.retry_after
  end

  return math.min(policy.max_delay, policy.initial_delay * 2 ^ (index - 1))
end

function RetryModel:request(history, settings, options)
  local failures = {}
  local stream = options and options.stream
  local context = deadline.build_context(deadline.get_current())
  local response

  for index = 1, self.max_attempts do
    local started = types.now(self.env)
    local ok, outcome = pcall(self.model.request, self.model, history, settings, options)
    if ok then
      response = outcome
      break
    end

    local finished = types.now(self.env)
    local partial = stream and #stream.response.blocks > 0
    local delay = not partial and RetryModel.calculate_delay(self, outcome, index) or nil
    local remaining = context.remaining_time()
    if delay == nil or (remaining and delay >= remaining) then
      if #failures > 0 and errors.is_provider(outcome) then
        outcome = object.extend(outcome, {
          failed_attempts = list.extend(failures, outcome.failed_attempts or {}),
        })
      end
      error(outcome, 0)
    end

    failures[#failures + 1] = attempt.ModelRequestAttempt({
      model_name = Model.get_name(self.model),
      provider_name = Model.get_provider(self.model),
      kind = 'retry',
      outcome = 'error',
      error = errors.describe(outcome),
      timestamp = finished,
      duration = math.max(0, (finished.seconds - started.seconds) + (finished.micro - started.micro) / 1000000),
      retry_after = outcome.retry_after,
    }, self.env)
    self.scheduler:sleep(delay)
  end

  if #failures > 0 then response.failed_attempts = list.extend(failures, response.failed_attempts or {}) end
  return response
end

return RetryModel
