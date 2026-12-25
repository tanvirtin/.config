local object = require('core.utils.object')
local core_list = require('core.utils.list')
local paused_turn = require('acp.paused_turn')
local config = require('agent_ui.types.config')
local session = require('agent_ui.types.session')

local acp_config = {}

local function str(value)
  return type(value) == 'string' and value or nil
end

local function choices(list)
  local out = {}

  for _, choice in ipairs(type(list) == 'table' and list or {}) do
    if type(choice) == 'table' and type(choice.options) == 'table' then
      core_list.extend(out, choices(choice.options))
    elseif type(choice) == 'table' and str(choice.value) then
      out[#out + 1] =
        config.Choice({ value = choice.value, name = str(choice.name), description = str(choice.description) })
    end
  end

  return out
end

local function has_mode(options)
  return config.find(options, config.MODE) ~= nil
end

function acp_config.options(config_options, modes)
  local out = {}

  for _, option in ipairs(type(config_options) == 'table' and config_options or {}) do
    if type(option) == 'table' and str(option.id) then
      local current = option.currentValue
      local typed = type(current) == 'string' or type(current) == 'boolean' or type(current) == 'number'

      out[#out + 1] = config.Option({
        id = option.id,
        name = str(option.name),
        description = str(option.description),
        category = str(option.category),
        kind = str(option.type),
        current = typed and current or nil,
        choices = choices(option.options),
      })
    end
  end

  if type(modes) == 'table' and type(modes.availableModes) == 'table' and not has_mode(out) then
    out[#out + 1] = config.Option({
      id = config.MODE,
      name = 'Mode',
      category = config.MODE,
      kind = 'select',
      current = str(modes.currentModeId),
      choices = object.map(
        function(mode)
          return config.Choice({ value = mode.id, name = str(mode.name), description = str(mode.description) })
        end,
        object.filter(function(mode)
          return type(mode) == 'table' and str(mode.id) ~= nil
        end, modes.availableModes)
      ),
    })
  end

  return out
end

function acp_config.has_legacy_modes(result)
  if type(result) ~= 'table' or type(result.modes) ~= 'table' or type(result.modes.availableModes) ~= 'table' then
    return false
  end

  return not has_mode(acp_config.options(result.configOptions))
end

function acp_config.opened(result)
  result = type(result) == 'table' and result or {}

  return session.Opened({
    id = str(result.sessionId),
    has_paused_turn = type(result._meta) == 'table' and result._meta[paused_turn.HAS_PAUSED_TURN] == true or nil,
    options = acp_config.options(result.configOptions, result.modes),
  })
end

function acp_config.stored(entry)
  return session.Stored({ id = entry.sessionId, title = str(entry.title), updated_at = str(entry.updatedAt) })
end

return acp_config
