local deadline = {}
local main = {}
local scopes = setmetatable({}, { __mode = 'k' })

function deadline.get_current()
  return scopes[coroutine.running() or main]
end

function deadline.call(scope, fn, ...)
  if not scope then return pcall(fn, ...) end

  local thread = coroutine.running() or main
  local previous = scopes[thread]
  scopes[thread] = scope
  local function restore(...)
    scopes[thread] = previous
    return ...
  end

  return restore(pcall(fn, ...))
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
