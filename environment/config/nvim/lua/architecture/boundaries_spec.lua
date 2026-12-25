local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function matches_any(name, prefixes)
  for _, prefix in ipairs(prefixes or {}) do
    if rules.has_prefix(name, prefix) then return true end
  end

  return false
end

local function matches_forbidden(target, boundary)
  if matches_any(target, boundary.forbid) then return true end

  for _, prefix in ipairs(boundary.forbid_submodules or {}) do
    if target:sub(1, #prefix + 1) == prefix .. '.' then return true end
  end

  return false
end

describe('agent_ui boundaries:', function()
  for _, boundary in ipairs(rules.BOUNDARIES) do
    it(boundary.name, function()
      local found = {}

      for _, module in ipairs(project.agent_ui()) do
        if matches_any(module.name, boundary.from) and not matches_any(module.name, boundary.except) then
          for _, req in ipairs(module.requires) do
            if req.literal and matches_forbidden(req.name, boundary) then
              found[#found + 1] = string.format('%s:%d: %s %s', module.path, req.line, req.call, req.name)
            end
          end
        end
      end

      eq({}, found)
    end)
  end

  it('speaks no wire protocol outside its server', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if not rules.has_prefix(module.name, 'agent_ui.servers') then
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
