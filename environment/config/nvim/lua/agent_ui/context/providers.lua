local lazy = require('core.lazy')
local file = lazy('agent_ui.context.file')
local picker = lazy('agent_ui.context.picker')
local explorer = lazy('agent_ui.context.explorer')
local terminal = lazy('agent_ui.context.terminal')
local quickfix = lazy('agent_ui.context.quickfix')

local providers = {}
local readers = { explorer, terminal, quickfix, picker }

function providers.register(provider)
  table.insert(readers, 1, provider)
end

function providers.validate(items)
  if type(items) ~= 'table' or not items[1] then return false end
  for _, item in ipairs(items) do
    if type(item) ~= 'table' or type(item.label) ~= 'string' or type(item.text) ~= 'string' then return false end
  end
  return true
end

function providers.capture(window)
  for _, provider in ipairs(readers) do
    local ok, items = pcall(provider.capture, window)
    if ok and providers.validate(items) then return items end
  end

  return file.capture(window)
end

return providers
