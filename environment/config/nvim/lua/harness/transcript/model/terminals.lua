local Terminal = require('acp.terminal.Terminal')

local terminals = {}

local by_history = setmetatable({}, { __mode = 'k' })

function terminals.of(history, id, updates)
  local known = by_history[history]

  if not known then
    known = {}
    by_history[history] = known
  end

  local entry = known[id]

  if not entry or entry.applied > #updates then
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
