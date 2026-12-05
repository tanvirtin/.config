local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

local function names(dir)
  local out = {}

  for _, path in ipairs(vim.fn.globpath(dir, '*.lua', false, true)) do
    local name = vim.fs.basename(path):gsub('%.lua$', '')

    if name ~= 'init' and not name:match('_spec$') then out[name] = true end
  end

  return out
end

local function compare(found, label, listed, actual)
  local seen = {}

  for _, name in ipairs(listed) do
    seen[name] = true

    if not actual[name] then found[#found + 1] = string.format('%s: lists %s, which does not exist', label, name) end
  end

  for name in pairs(actual) do
    if not seen[name] then found[#found + 1] = string.format('%s: does not list %s', label, name) end
  end
end

describe('registries:', function()
  it('loads every settings module', function()
    local found = {}
    local init = project.load('lua/harness/settings/init.lua')
    local listed = source.assigned_strings(init.root, init.source, 'settings.NAMES')

    compare(found, 'harness/settings/init.lua', listed, names('lua/harness/settings'))

    table.sort(found)
    eq({}, found)
  end)

  it('exposes every cli command', function()
    local found = {}
    local router = project.load('lua/harness/cli/router.lua')
    local listed = source.assigned_strings(router.root, router.source, 'router.COMMANDS')

    compare(found, 'harness/cli/router.lua', listed, names('lua/harness/cli/commands'))

    table.sort(found)
    eq({}, found)
  end)

  it('registers every feature', function()
    local found = {}
    local init = project.load('lua/harness/init.lua')
    local listed = {}

    for _, require in ipairs(init.requires) do
      if require.literal and rules.prefix(require.name, 'harness.features') then
        listed[#listed + 1] = require.name:gsub('^harness%.features%.', '')
      end
    end

    compare(found, 'harness/init.lua', listed, names('lua/harness/features'))

    table.sort(found)
    eq({}, found)
  end)

  it('maps every server directory to a module', function()
    local found = {}
    local init = project.load('lua/harness/servers/init.lua')
    local modules = project.names(project.scan('lua/harness'))
    local listed = {}

    for _, target in ipairs(source.assigned_strings(init.root, init.source, 'servers.MODULES')) do
      listed[#listed + 1] = target

      if not modules[target] then found[#found + 1] = 'harness/servers/init.lua: MODULES points at ' .. target end
    end

    for _, target in ipairs(source.assigned_strings(init.root, init.source, 'servers.SIMULATORS')) do
      listed[#listed + 1] = target

      if not modules[target] then found[#found + 1] = 'harness/servers/init.lua: SIMULATORS points at ' .. target end
    end

    for _, path in ipairs(vim.fn.globpath('lua/harness/servers', '*/init.lua', false, true)) do
      local name = path:gsub('^lua/', ''):gsub('/init%.lua$', ''):gsub('/', '.')
      local covered = false

      for _, target in ipairs(listed) do
        covered = covered or target == name or target:match('^' .. vim.pesc(name) .. '%.') ~= nil
      end

      if not covered then found[#found + 1] = 'harness/servers/init.lua: does not use ' .. name end
    end

    table.sort(found)
    eq({}, found)
  end)
end)
