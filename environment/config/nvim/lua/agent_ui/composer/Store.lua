local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local fs = lazy('core.system.fs')
local Object = lazy('core.Object')
local json = lazy('core.utils.json')
local console = lazy('core.console')
local object = lazy('core.utils.object')

local ComposerStore = Object:extend()

ComposerStore.LIMIT = 200

function ComposerStore:constructor()
  return {
    drafts = setmetatable({}, { __mode = 'k' }),
    loaded = setmetatable({}, { __mode = 'k' }),
    pending = {},
    sent = {},
  }
end

function ComposerStore.get_path(dir, name, id)
  if not dir or not name or not id or id == '' or not fs.is_dir(dir) then return nil end
  return fs.get_state_path('agent-drafts', json.encode({ dir, name, id }))
end

function ComposerStore.read(session)
  local path = ComposerStore.get_path(session.dir, session.agent and session.agent.name, session.id)
  local data = path and fs.read_file(path)
  if not data then return nil end

  local lines = json.decode(table.concat(data, '\n'))
  if type(lines) ~= 'table' or #lines == 0 then return nil end
  for _, line in ipairs(lines) do
    if type(line) ~= 'string' or line:find('\n', 1, true) then return nil end
  end
  return lines
end

function ComposerStore:draft(session)
  if self.loaded[session] or self.drafts[session] or self.pending[session] then return self.drafts[session] end
  self.loaded[session] = true
  local ok, lines = pcall(ComposerStore.read, session)
  if ok then self.drafts[session] = lines end
  return self.drafts[session]
end

function ComposerStore.save(dir, name, id, lines)
  local path = ComposerStore.get_path(dir, name, id)
  if not path then return true end
  if not lines then return not fs.exists(path) or fs.remove_file(path) end
  return fs.write_private(path, json.encode(lines))
end

function ComposerStore:flush(session)
  local timer = self.pending[session]
  if timer then timer:close() end
  self.pending[session] = nil
  local ok, saved =
    pcall(ComposerStore.save, session.dir, session.agent and session.agent.name, session.id, self.drafts[session])
  if not ok or not saved then console.warn('Agent: could not update the saved draft') end
  return self
end

function ComposerStore:set_draft(session, lines, defer)
  self.loaded[session] = true
  self.drafts[session] = lines
  if not defer then return self:flush(session) end

  if self.pending[session] then return self end
  local timer = Timer()
  self.pending[session] = timer
  timer:after(150, function()
    if self.pending[session] == timer then self:flush(session) end
  end)
  return self
end

function ComposerStore:remember(text)
  self.sent[#self.sent + 1] = text

  if #self.sent > ComposerStore.LIMIT then table.remove(self.sent, 1) end

  return self
end

function ComposerStore:clear(session)
  return self:set_draft(session, nil)
end

function ComposerStore:clear_if_sent(session, lines)
  if object.deep_equal(self:draft(session), lines) then self:clear(session) end
end

return ComposerStore
