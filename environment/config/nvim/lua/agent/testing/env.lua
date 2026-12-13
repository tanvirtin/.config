local env = {}

function env.freeze()
  local counter = 0

  return {
    get_time = function()
      return 946684800
    end,
    generate_id = function()
      counter = counter + 1

      return counter
    end,
  }
end

return env
