-- Discovers Lua modules, parses each one once, and exposes the questions the
-- architecture rules ask of it. Parsing is cached for the life of the vusted
-- process, so the whole suite reads and parses the tree a single time.

local source = require('architecture.support.source')

local project = {}

local cache = {}

function project.name(path)
  return path:gsub('^lua/', ''):gsub('%.lua$', ''):gsub('/init$', ''):gsub('/', '.')
end

function project.load(path)
  local text = table.concat(vim.fn.readfile(path), '\n')
  local tree = source.tree(text)

  return {
    path = path,
    name = project.name(path),
    source = text,
    root = tree,
    requires = source.requires(tree, text),
  }
end

function project.scan(root)
  if cache[root] then return cache[root] end

  local out = {}

  for _, path in ipairs(vim.fn.globpath(root, '**/*.lua', false, true)) do
    if not path:match('_spec%.lua$') then out[#out + 1] = project.load(path) end
  end

  table.sort(out, function(a, b)
    return a.name < b.name
  end)

  cache[root] = out

  return out
end

function project.harness()
  if cache.harness then return cache.harness end

  local out = {}

  for _, module in ipairs(project.scan('lua/harness')) do
    if not module.path:match('^lua/harness/sim/') then out[#out + 1] = module end
  end

  cache.harness = out

  return out
end

function project.names(modules)
  local out = {}

  for _, module in ipairs(modules) do
    out[module.name] = true
  end

  return out
end

function project.class_modules(modules)
  local out = {}

  for _, module in ipairs(modules) do
    if source.defines_class(module.root, module.source) then out[#out + 1] = module end
  end

  return out
end

return project
