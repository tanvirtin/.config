local clock = require('ui.clock')

local resources = {}

function resources.count_timers()
  local count = 0
  vim.uv.walk(function(handle)
    if handle:get_type() == 'timer' and handle:is_active() and not handle:is_closing() then count = count + 1 end
  end)
  return count
end

function resources.capture()
  vim.wait(100)
  collectgarbage('collect')
  return {
    retained_heap = collectgarbage('count'),
    retained_buffers = #vim.api.nvim_list_bufs(),
    retained_windows = #vim.api.nvim_list_wins(),
    retained_subscribers = clock.count(),
    retained_timers = resources.count_timers(),
  }
end

function resources.get_growth(before, after)
  local growth = {}
  for name, value in pairs(before) do
    growth[name] = math.max(0, after[name] - value)
  end
  return growth
end

return resources
