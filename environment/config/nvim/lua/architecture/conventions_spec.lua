local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function file_name(module)
  return (vim.fs.basename(module.path):gsub('%.lua$', ''))
end

local function pascal(module)
  return file_name(module):match('^%u') ~= nil
end

describe('agent_ui conventions:', function()
  it('defines a class in every PascalCase file, as vgit names them', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if
        pascal(module)
        and not module.name:find(rules.PASCAL_EXEMPT)
        and not source.defines_class(module.root, module.source)
      then
        found[#found + 1] = module.name
      end
    end

    eq({}, found)
  end)

  it('names every file that returns a class in PascalCase', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      if not pascal(module) and source.returns_class(module.root, module.source) then
        found[#found + 1] = module.name
      end
    end

    eq({}, found)
  end)

  it('orders its requires by length, shortest first', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      for _, block in ipairs(source.require_declarations(module.root, module.source)) do
        for i = 2, #block do
          if block[i].length < block[i - 1].length then
            found[#found + 1] = string.format('%s:%d: %s', module.path, block[i].line, block[i].name or 'require')
          end
        end
      end
    end

    eq({}, found)
  end)

  it('requires every agent_ui module by its exact name', function()
    local names, found = project.names(project.agent_ui()), {}

    for _, module in ipairs(project.agent_ui()) do
      for _, require in ipairs(module.requires) do
        if require.literal and rules.prefix(require.name, 'agent_ui') and not names[require.name] then
          found[#found + 1] = string.format('%s:%d: %s -> %s', module.path, require.line, module.name, require.name)
        end
      end
    end

    eq({}, found)
  end)
end)

describe('shared conventions:', function()
  it('keeps a class and its PascalCase module together', function()
    local found = {}

    for _, module in ipairs(project.scan('lua/agent')) do
      local name = vim.fs.basename(module.path):gsub('%.lua$', '')
      local pascal = name:match('^%u') ~= nil

      if pascal and not source.defines_class(module.root, module.source) then
        found[#found + 1] = string.format('%s: a PascalCase module must define a class', module.path)
      elseif not pascal and source.returns_class(module.root, module.source) then
        found[#found + 1] = string.format('%s: a class must live in a PascalCase module', module.path)
      end
    end

    table.sort(found)
    eq({}, found)
  end)
end)
