local env = {}

function env.frozen()
  local counter = 0

  return {
    now = function()
      return 946684800
    end,
    next_id = function()
      counter = counter + 1

      return counter
    end,
  }
end

return env
