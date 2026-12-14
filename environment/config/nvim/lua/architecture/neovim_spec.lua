local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function accesses(module)
  return source.vim_accesses(module.root, module.source)
end

local function raw(module)
  local out = {}

  for _, access in ipairs(accesses(module)) do
    if not rules.UTILITY[access.name] then out[#out + 1] = access end
  end

  return out
end

describe('Neovim utility wrappers:', function()
  it('keeps vim.deepcopy behind core.utils.object.deep_copy', function()
    local found = {}
    local modules = { project.load('init.lua') }

    for _, root in ipairs({ 'lua', 'bench', 'scripts' }) do
      vim.list_extend(modules, project.scan(root, true))
    end

    for _, module in ipairs(modules) do
      if module.path ~= 'lua/core/utils/object.lua' then
        for _, access in ipairs(accesses(module)) do
          if access.name == 'deepcopy' then
            found[#found + 1] = string.format('%s:%d: use object.deep_copy', module.path, access.line)
          end
        end
      end
    end

    eq({}, found)
  end)
end)

describe('agent_ui Neovim usage:', function()
  it('calls Neovim only through core and ui, and only ever less than before', function()
    local over = {}

    for _, module in ipairs(project.agent_ui()) do
      local count = #raw(module)
      local allowed = rules.NEOVIM_ALLOWED[module.name] or 0

      if count > allowed then
        over[#over + 1] = string.format('%s: %d raw vim.* accesses (allowed %d)', module.name, count, allowed)
      end
    end

    eq({}, over)
  end)

  it('keeps the allowlist tight, so every removal is locked in', function()
    local loose = {}

    for _, module in ipairs(project.agent_ui()) do
      local allowed = rules.NEOVIM_ALLOWED[module.name]
      local count = #raw(module)

      if allowed and count < allowed then
        loose[#loose + 1] = string.format('%s: allowed %d, now %d', module.name, allowed, count)
      end
    end

    eq({}, loose)
  end)

  it('uses only approved Neovim helpers outside core and ui', function()
    local found = {}

    for _, module in ipairs(project.agent_ui()) do
      for _, access in ipairs(accesses(module)) do
        if not rules.NEOVIM_SET[access.name] and not rules.UTILITY[access.name] then
          found[#found + 1] = string.format('%s:%d: vim.%s', module.path, access.line, access.name)
        end
      end
    end

    eq({}, found)
  end)
end)
