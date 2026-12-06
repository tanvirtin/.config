local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function methods(module)
  local out = {}

  for _, method in ipairs(source.functions(module.root, module.source)) do
    out[method.name] = out[method.name] or {}
    out[method.name][#out[method.name] + 1] = method
  end

  return out
end

local function report(found, module, defined, name, only_colon)
  if not defined[name] then
    found[#found + 1] = string.format('%s: has no %s', module.path, name)

    return
  end

  if not only_colon then return end

  for _, method in ipairs(defined[name]) do
    if method.kind ~= 'method_index_expression' then
      found[#found + 1] = string.format('%s:%d: %s is static, declare it with a colon', module.path, method.line, name)
    end
  end
end

describe('agent_ui patterns:', function()
  it('gives every feature a constructor, register_events and cleanup', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if rules.prefix(module.name, 'agent_ui.features') then
        local defined = methods(module)

        report(found, module, defined, 'constructor', true)
        report(found, module, defined, 'register_events', true)
        report(found, module, defined, 'cleanup', true)
      end
    end

    table.sort(found)
    eq({}, found)
  end)

  it('gives every transcript effect a step', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if rules.prefix(module.name, 'agent_ui.transcript.effects') and module.name ~= 'agent_ui.transcript.effects' then
        report(found, module, methods(module), 'step', true)
      end
    end

    table.sort(found)
    eq({}, found)
  end)

  it('keeps the calculators free of Neovim', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if module.path:find('/calculators/') then
        for _, access in ipairs(source.vim_accesses(module.root, module.source)) do
          found[#found + 1] = string.format('%s:%d: vim.%s', module.path, access.line, access.name)
        end
      end
    end

    eq({}, found)
  end)
end)
