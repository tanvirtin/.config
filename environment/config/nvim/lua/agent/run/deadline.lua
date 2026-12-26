local deadline = {}
local main = {}
local scopes = setmetatable({}, { __mode = 'k' })

function deadline.get_current()
  return scopes[coroutine.running() or main]
end

function deadline.call(scope, fn, ...)
  local thread = coroutine.running() or main
  local previous = scopes[thread]
  if scope then scopes[thread] = scope end
  local ok, value = pcall(fn, ...)
  scopes[thread] = previous
  return { ok = ok, value = value }
end

---@class agent.run.DeadlineContext
---@field deadline? number
---@field remaining_time fun(): number?

---@return agent.run.DeadlineContext
function deadline.build_context(scope)
  return {
    deadline = scope and scope.at,
    remaining_time = function()
      if not (scope and scope.at) then return nil end

      return math.max(0, scope.at - scope.scheduler:get_time())
    end,
  }
end

return deadline
