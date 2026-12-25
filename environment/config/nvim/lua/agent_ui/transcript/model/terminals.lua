local Terminal = require('acp.terminal.Terminal')

local terminals = {}

local by_history = setmetatable({}, { __mode = 'k' })

function terminals.of(source, id, updates)
  if type(source) == 'table' and type(source.get_terminal) == 'function' then
    return source:get_terminal(id, updates)
  end

  local known = by_history[source]

  if not known then
    known = {}
    by_history[source] = known
  end

  local entry = known[id]

  if not entry or entry.applied > #updates then
    if entry then entry.terminal:close() end

    entry = { terminal = Terminal(id), applied = 0 }
    known[id] = entry
  end

  for i = entry.applied + 1, #updates do
    entry.terminal:apply(updates[i])
  end

  entry.applied = #updates

  return entry.terminal
end

return terminals
