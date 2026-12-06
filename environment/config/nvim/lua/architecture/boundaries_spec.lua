local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function under(name, prefix)
  return rules.prefix(name, prefix)
end

describe('agent_ui boundaries:', function()
  it('reaches a server only through agent_ui.servers', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if not under(module.name, 'agent_ui.servers') then
        for _, require in ipairs(module.requires) do
          if require.literal and require.name:match('^agent_ui%.servers%.') then
            found[#found + 1] = string.format('%s:%d: %s %s', module.path, require.line, require.call, require.name)
          end
        end
      end
    end

    eq({}, found)
  end)

  it('speaks no wire protocol outside its server', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if not under(module.name, 'agent_ui.servers') then
        for _, word in ipairs(source.words(module.root, module.source)) do
          for _, banned in ipairs(rules.WIRE) do
            local hit = banned.identifier and word.kind == 'identifier' and word.value == banned.identifier
            hit = hit or (banned.string and word.kind == 'string' and word.value:find(banned.string, 1, true) ~= nil)

            if hit then
              found[#found + 1] = string.format('%s:%d: %s', module.path, word.line, banned.identifier or banned.string)
            end
          end
        end
      end
    end

    eq({}, found)
  end)

  it('talks to vgit only through agent_ui.vgit', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if module.name ~= 'agent_ui.vgit' then
        for _, require in ipairs(module.requires) do
          if require.literal and under(require.name, 'vgit') then
            found[#found + 1] = string.format('%s:%d: %s %s', module.path, require.line, require.call, require.name)
          end
        end
      end
    end

    eq({}, found)
  end)

  it('lets the UI reach the session domain only through agent_ui.client', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      local ui = false

      for _, prefix in ipairs(rules.UI) do
        ui = ui or under(module.name, prefix)
      end

      if ui then
        for _, require in ipairs(module.requires) do
          if require.literal then
            for _, domain in ipairs(rules.DOMAIN) do
              if under(require.name, domain) then
                found[#found + 1] = string.format('%s:%d: %s %s', module.path, require.line, require.call, require.name)
              end
            end
          end
        end
      end
    end

    eq({}, found)
  end)
end)
