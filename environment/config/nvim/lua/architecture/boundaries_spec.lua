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

  it('keeps agent_ui.agents independent of agent_ui.permissions', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if under(module.name, 'agent_ui.agents') then
        for _, require in ipairs(module.requires) do
          if require.literal and under(require.name, 'agent_ui.permissions') then
            found[#found + 1] = string.format('%s:%d: %s %s', module.path, require.line, require.call, require.name)
          end
        end
      end
    end

    eq({}, found)
  end)

  it('keeps session subpackages decoupled from hub and workspace orchestration', function()
    local found = {}
    local forbidden = {
      'agent_ui.session.Workspace',
      'agent_ui.session.store',
      'agent_ui.session.hub',
      'agent_ui.session.SessionHub',
    }

    for _, module in ipairs(project.agent_ui()) do
      local is_subpackage = under(module.name, 'agent_ui.session.history')
        or under(module.name, 'agent_ui.session.queue')
        or (under(module.name, 'agent_ui.session.gates') and module.name ~= 'agent_ui.session.gates.Admission')
      if is_subpackage then
        for _, require in ipairs(module.requires) do
          if require.literal then
            for _, target in ipairs(forbidden) do
              if under(require.name, target) then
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

describe('provider and mcp boundaries:', function()
  it('keeps provider-specific names out of agent.providers.init', function()
    local module = project.load('lua/agent/providers/init.lua')
    local catalog = require('agent.providers.catalog')
    local found = {}

    for _, word in ipairs(source.words(module.root, module.source)) do
      if word.kind == 'string' and catalog.PROVIDERS[word.value] and word.value ~= 'openai' then
        found[#found + 1] = string.format('%s:%d: %s', module.path, word.line, word.value)
      end
    end

    eq({}, found)
  end)

  it('keeps tool-specific names out of nvim_mcp.server', function()
    local module = project.load('lua/nvim_mcp/server.lua')
    local tools = require('nvim_mcp.tools')
    local names = {}
    for _, entry in ipairs(tools.entries()) do
      names[entry.name] = true
    end
    names.session_new = true
    names.session_map = true
    names.session_wait = true

    local found = {}
    for _, word in ipairs(source.words(module.root, module.source)) do
      if (word.kind == 'identifier' or word.kind == 'string') and names[word.value] then
        found[#found + 1] = string.format('%s:%d: %s', module.path, word.line, word.value)
      end
    end

    eq({}, found)
  end)
end)
