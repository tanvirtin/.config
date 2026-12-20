local lazy = require('core.lazy')
local list = lazy('core.utils.list')
local file = lazy('agent_ui.context.file')
local diff = lazy('agent_ui.context.diff')
local picker = lazy('agent_ui.context.picker')
local explorer = lazy('agent_ui.context.explorer')
local terminal = lazy('agent_ui.context.terminal')
local quickfix = lazy('agent_ui.context.quickfix')
local diagnostics = lazy('agent_ui.context.diagnostics')

local providers = {}
local readers = { explorer, terminal, quickfix, picker }
local supplements = { diagnostics, diff }

function providers.register(provider)
  assert(type(provider.capture) == 'function', 'context provider requires capture(window)')
  local target = provider.scope == 'file' and supplements or readers
  local entry = { capture = provider.capture }
  table.insert(target, 1, entry)

  return function()
    for i, current in ipairs(target) do
      if current == entry then
        table.remove(target, i)
        return
      end
    end
  end
end

function providers.validate(items)
  if type(items) ~= 'table' or not items[1] then return false end
  for _, item in ipairs(items) do
    if type(item) ~= 'table' or type(item.label) ~= 'string' or type(item.text) ~= 'string' then return false end
  end
  return true
end

function providers.read(provider, window)
  local ok, items = pcall(provider.capture, window)
  if ok and providers.validate(items) then return items end
end

function providers.capture(window)
  for _, provider in ipairs(readers) do
    local items = providers.read(provider, window)
    if items then return items end
  end

  local items = file.capture(window)
  if window:get_buffer():get_option('buftype') == '' then
    for _, provider in ipairs(supplements) do
      local extra = providers.read(provider, window)
      if extra then list.extend(items, extra) end
    end
  end

  return items
end

return providers
