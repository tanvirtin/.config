local str = require('core.utils.str')
local dataclass = require('core.dataclass')

local session = {}

session.Opened = dataclass.define('OpenedSession', {
  id = { type = 'string' },
  has_paused_turn = { type = 'boolean' },
  options = {
    type = 'table',
    default = function()
      return {}
    end,
  },
})

session.Stored = dataclass.define('StoredSession', {
  id = { type = 'string', required = true },
  title = { type = 'string' },
  updated_at = { type = 'string' },
})

session.TITLE_LONG = 60

function session.get_identity(agent, id, dir)
  local agent_name = type(agent) == 'table' and agent.name or agent

  if dir ~= nil then return tostring(dir) .. '\0' .. tostring(agent_name or '') .. '\0' .. tostring(id or '') end

  return tostring(agent_name or '') .. '\0' .. tostring(id or '')
end

function session.label(value)
  if type(value) ~= 'table' then return 'untitled' end

  return value.title or (value.agent and value.agent.name) or 'untitled'
end

function session.title(text)
  if type(text) ~= 'string' then return nil end

  repeat
    local stripped = text
      :gsub('^%s*<agent%-instructions>.-</agent%-instructions>%s*', '')
      :gsub('^%s*<editor%-context>.-</editor%-context>%s*', '')
    if stripped == text then break end
    text = stripped
  until false

  if text:match('^%s*<agent%-instructions>') or text:match('^%s*<editor%-context>') then return nil end

  text = str.trim((text:gsub('%s+', ' ')))

  local starts = {}

  for at in text:gmatch('[%.!?]%s*()[%u`"]') do
    if at <= #text then starts[#starts + 1] = at end
  end

  if #starts >= 2 or (#starts == 1 and #text > session.TITLE_LONG) then text = text:sub(starts[#starts]) end

  text = text:gsub('%.$', '')

  return text ~= '' and text or nil
end

return session
