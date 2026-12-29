local source = require('architecture.support.source')

local project = {}

local cache = {}

function project.get_name(path)
  return (path:gsub('^lua/', ''):gsub('%.lua$', ''):gsub('/init$', ''):gsub('/', '.'))
end

function project.load(path)
  local text = table.concat(vim.fn.readfile(path), '\n')
  local tree = source.tree(text)

  return {
    path = path,
    name = project.get_name(path),
    source = text,
    root = tree,
    requires = source.requires(tree, text),
  }
end

function project.scan(root, include_specs)
  local key = include_specs and root .. ':including_specs' or root
  if cache[key] then return cache[key] end

  local out = {}

  for _, path in ipairs(vim.fn.globpath(root, '**/*.lua', false, true)) do
    if include_specs or not path:match('_spec%.lua$') then out[#out + 1] = project.load(path) end
  end

  table.sort(out, function(a, b)
    return a.name < b.name
  end)

  cache[key] = out

  return out
end

function project.collect_agent_ui()
  if cache.agent_ui then return cache.agent_ui end

  local out = {}

  for _, module in ipairs(project.scan('lua/agent_ui')) do
    if not module.path:match('^lua/agent_ui/sim/') then out[#out + 1] = module end
  end

  cache.agent_ui = out

  return out
end

function project.collect_names(modules)
  local out = {}

  for _, module in ipairs(modules) do
    out[module.name] = true
  end

  for _, path in ipairs(vim.fn.globpath('../../../editor', '**/*.vex', false, true)) do
    local name = path:sub(#'../../../editor/' + 1):gsub('%.vex$', ''):gsub('/init$', ''):gsub('/', '.')
    name = name:gsub('^hosts%.nvim%.', 'config.'):gsub('^hosts%.nvim$', 'config')
    out[name] = true
  end

  return out
end

function project.collect_class_modules(modules)
  local out = {}

  for _, module in ipairs(modules) do
    if source.defines_class(module.root, module.source) then out[#out + 1] = module end
  end

  return out
end

function project._visit_cycle(name, path, graph, state)
  if state.done[name] then return end

  if state.visiting[name] then
    state.found[#state.found + 1] = table.concat(path, ' -> ') .. ' -> ' .. name
    return
  end

  state.visiting[name] = true
  path[#path + 1] = name

  for _, target in ipairs(graph[name]) do
    project._visit_cycle(target, path, graph, state)
  end

  path[#path] = nil
  state.visiting[name] = nil
  state.done[name] = true
end

function project.find_cycles(modules, edges)
  local graph, names = {}, {}

  for _, module in ipairs(modules) do
    names[module.name] = true
    graph[module.name] = {}
  end

  for _, module in ipairs(modules) do
    for _, target in ipairs(edges(module)) do
      if names[target] then graph[module.name][#graph[module.name] + 1] = target end
    end
  end

  local state = { visiting = {}, done = {}, found = {} }

  for name in pairs(graph) do
    project._visit_cycle(name, {}, graph, state)
  end

  table.sort(state.found)

  return state.found
end

project.name = project.get_name
project.agent_ui = project.collect_agent_ui
project.names = project.collect_names
project.class_modules = project.collect_class_modules
project.cycles = project.find_cycles

return project
